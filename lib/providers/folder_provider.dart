import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/strategy/local_library_view.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/collab/cloud_library_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/const/folder_icons.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/domain/folder.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/collab/move_to_cloud_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/remote_library_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/pinned_items_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/services/cloud_library_action.dart';
import 'package:icarus/services/cloud_needs_connection.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:uuid/uuid.dart';

export 'package:icarus/domain/folder.dart' show Folder, FolderColor;

final folderProvider =
    NotifierProvider<FolderProvider, String?>(FolderProvider.new);

class FolderProvider extends Notifier<String?> {
  String? _localCurrentFolderId;
  String? _cloudCurrentFolderId;

  Future<Folder> createFolder({
    required String name,
    required int iconId,
    required FolderColor color,
    Color? customColor,
    String? parentID,
    LibraryWorkspace? workspace,
  }) async {
    final targetWorkspace = workspace ?? _currentWorkspace;
    final newFolder = Folder(
      iconId: iconId,
      name: name,
      id: const Uuid().v4(),
      dateCreated: DateTime.now(),
      parentID: parentID ?? _currentFolderIdForWorkspace(targetWorkspace),
      customColor: customColor,
      color: color,
    );

    if (targetWorkspace == LibraryWorkspace.cloud) {
      if (refuseCloudChangeWhileOffline(
        ref.read(l10nProvider),
        ref.read(cloudLibraryShowsCopyProvider),
      )) {
        throw StateError(cloudNeedsConnectionMessage);
      }
      final icon = FolderIconRegistry.resolve(newFolder.iconId).iconData;
      try {
        await ref.read(convexStrategyRepositoryProvider).createFolder(
              publicId: newFolder.id,
              name: name,
              parentFolderPublicId: newFolder.parentID,
              iconId: newFolder.iconId,
              iconCodePoint: icon?.codePoint,
              iconFontFamily: icon?.fontFamily,
              iconFontPackage: icon?.fontPackage,
              color: color.name,
              customColorValue: customColor?.toARGB32(),
            );
        ref.invalidate(cloudFolderTreeProvider);
        return newFolder;
      } catch (error, stackTrace) {
        await _maybeReportCloudUnauthenticated(
          source: 'folder:create',
          error: error,
          stackTrace: stackTrace,
        );
        // Do NOT fall through to the local write: that silently created a
        // local folder from the cloud view whenever the server call failed.
        Settings.showToast(
          message: ref.read(l10nProvider).folderMsgCreateCloudFailed,
          backgroundColor: Settings.tacticalVioletTheme.destructive,
        );
        rethrow;
      }
    }

    if (!ref.read(platformPolicyProvider).allowsLocalLibrary) {
      // Refuse rather than save into a library this platform keeps hidden.
      throw StateError('Folders here are created in the cloud only.');
    }
    if (ref.read(libraryWaitsForCloudProvider)) {
      throw StateError('New folders wait for the cloud library.');
    }
    (await const LocalLibrary().addFolder(newFolder)).orThrow();
    return newFolder;
  }

  void updateID(String? id) {
    updateWorkspaceFolderId(_currentWorkspace, id);
  }

  /// Enters [folderId], which lives in [store]. My Library shows folders from
  /// both stores side by side, so opening one also makes its store active.
  void openFolder({required String folderId, required LibraryWorkspace store}) {
    ref.read(libraryWorkspaceProvider.notifier).select(store);
    updateWorkspaceFolderId(store, folderId);
  }

  void clearID() {
    updateWorkspaceFolderId(_currentWorkspace, null);
  }

  void updateWorkspaceFolderId(LibraryWorkspace workspace, String? id) {
    _setFolderIdForWorkspace(workspace, id);
    if (_currentWorkspace == workspace) {
      state = id;
    }
  }

  String? currentFolderIdForWorkspace(LibraryWorkspace workspace) {
    return _currentFolderIdForWorkspace(workspace);
  }

  List<String> getFullPathIDs(Folder? folder) {
    List<String> pathIDs = [];
    Folder? currentFolder = folder;

    while (currentFolder != null) {
      pathIDs.insert(0, currentFolder.id);
      if (currentFolder.parentID != null) {
        currentFolder = findLocalFolderByID(currentFolder.parentID!);
      } else {
        currentFolder = null;
      }
    }

    return pathIDs;
  }

  List<Folder> findFolderChildren(String id) {
    return ref.read(localLibraryViewProvider).folderChildren(id);
  }

  Folder? findFolderByID(String id) {
    return _currentWorkspace == LibraryWorkspace.cloud
        ? null
        : findLocalFolderByID(id);
  }

  Folder? findLocalFolderByID(String id) {
    return ref.read(localLibraryViewProvider).folder(id);
  }

  Folder? findCloudFolderByID(
    String id,
    Iterable<CloudFolderEntry> cloudFolders,
  ) {
    return cloudFolders
        .where((entry) => entry.folder.id == id)
        .map((entry) => entry.folder)
        .firstOrNull;
  }

  Future<CloudLibraryActionResult> deleteFolder(
    String folderID, {
    LibraryWorkspace? workspace,
  }) async {
    final targetWorkspace = workspace ?? _currentWorkspace;
    if (targetWorkspace == LibraryWorkspace.cloud) {
      return _deleteCloudFolder(folderID);
    }
    return _deleteLocalFolder(folderID);
  }

  /// The server deletes only an empty folder, so the strategies go first,
  /// then the folders, each before its parent. What went stays gone when a
  /// later step fails, and trying again finishes the rest.
  /// Each call names the folder being deleted, so the server refuses
  /// anything moved out of it since the library was read.
  Future<CloudLibraryActionResult> _deleteCloudFolder(String folderID) async {
    final repository = ref.read(convexStrategyRepositoryProvider);
    final deletedStrategies = <String>[];
    var tree = [folderID];
    final result = await _runCloudAction(
      action: () async {
        final inventory = await repository.fetchInventory();
        tree = folderAndDescendantIds(folderID, inventory.folders);
        final treeIds = tree.toSet();
        // All at once: each is its own round trip to the server.
        await Future.wait([
          for (final MapEntry(key: strategyId, value: strategyFolderId)
              in inventory.strategies.entries)
            if (treeIds.contains(strategyFolderId))
              () async {
                final shell = await repository.fetchShell(strategyId);
                await repository.deleteStrategy(
                  strategyPublicId: strategyId,
                  expectedRevision: shell.header.revision,
                  withinFolderPublicId: folderID,
                );
                deletedStrategies.add(strategyId);
              }(),
        ]);
        for (final id in tree.reversed) {
          await repository.deleteFolder(id, withinFolderPublicId: folderID);
        }
        return true;
      },
      source: 'folder:delete',
      failureMessage: ref.read(l10nProvider).folderMsgDeleteCloudFailed,
    );
    // Refused or offline before anything went: the library is as it was.
    if (!result.didSucceed && deletedStrategies.isEmpty) return result;

    for (final id in deletedStrategies) {
      await ref.read(strategyProvider.notifier).forgetDeletedCloudStrategy(id);
    }
    if (result.didSucceed) {
      for (final id in tree) {
        await ref.read(pinnedItemsProvider.notifier).removePin(id);
      }
      if (tree.contains(_currentFolderIdForWorkspace(LibraryWorkspace.cloud))) {
        updateWorkspaceFolderId(LibraryWorkspace.cloud, null);
      }
    }
    ref.invalidate(cloudFoldersProvider);
    ref.invalidate(cloudFolderTreeProvider);
    ref.invalidate(cloudStrategyListProvider);
    return result;
  }

  /// Deletes the folder, its subfolders and every strategy in them. What
  /// goes is decided and taken off the library in one step, with nothing
  /// awaited in between: Hive drops the records from the library as each
  /// delete is called and writes them after. So nothing the user does while
  /// the delete finishes (the dialog can close) is caught in it. The files
  /// and pins of what went are removed afterwards.
  Future<CloudLibraryActionResult> _deleteLocalFolder(String folderID) async {
    const library = LocalLibrary();
    final folderIds = folderAndDescendantIds(folderID, {
      for (final folder in library.storedFolders) folder.id: folder.parentID,
    });
    final strategyIds = [
      for (final strategy in ref.read(localLibraryViewProvider).strategies.value)
        if (folderIds.contains(strategy.folderId)) strategy.id,
    ];

    // Deleting it would delete a strategy that is moving to the cloud.
    final moving = ref.read(movingToCloudProvider);
    if (folderIds.any(moving.contains) || strategyIds.any(moving.contains)) {
      return CloudLibraryActionResult.failed(
        ref.read(l10nProvider).folderMsgDeleteWhileMoving,
      );
    }

    // The two boxes are written separately. Should only one write land,
    // what is left still shows, and the next launch moves anything whose
    // folder is gone to the top level (moveOrphansToTopLevel).
    (await const LocalLibrary().deleteFoldersWithStrategies(
      folderIds: folderIds,
      strategyIds: strategyIds,
    ))
        .orThrow();

    final strategyNotifier = ref.read(strategyProvider.notifier);
    for (final id in strategyIds) {
      await strategyNotifier.forgetDeletedLocalStrategy(id);
    }
    for (final id in folderIds) {
      await ref.read(pinnedItemsProvider.notifier).removePin(id);
    }
    return CloudLibraryActionResult.succeeded;
  }

  Future<CloudLibraryActionResult> editFolder({
    required Folder folder,
    HiveFolderRecord? local,
    required String newName,
    required int newIconId,
    required FolderColor newColor,
    required Color? newCustomColor,
    LibraryWorkspace? workspace,
  }) async {
    final targetWorkspace = workspace ?? _currentWorkspace;
    if (targetWorkspace == LibraryWorkspace.cloud) {
      final newIcon = FolderIconRegistry.resolve(newIconId).iconData;
      final iconFontFamily = newIcon?.fontFamily;
      final iconFontPackage = newIcon?.fontPackage;
      final result = await _runCloudAction(
        action: () async {
          await ref.read(convexStrategyRepositoryProvider).updateFolder(
                folderPublicId: folder.id,
                name: newName,
                iconId: newIconId,
                iconCodePoint: newIcon?.codePoint,
                iconFontFamily: iconFontFamily,
                clearIconFontFamily: iconFontFamily == null,
                iconFontPackage: iconFontPackage,
                clearIconFontPackage: iconFontPackage == null,
                color: newColor.name,
                customColorValue: newCustomColor?.toARGB32(),
                clearCustomColorValue: newCustomColor == null,
              );
          return true;
        },
        source: 'folder:update',
        failureMessage: ref.read(l10nProvider).folderMsgUpdateCloudFailed,
      );
      if (!result.didSucceed) return result;

      ref.invalidate(cloudFoldersProvider);
      ref.invalidate(cloudFolderTreeProvider);
      return result;
    }

    (await const LocalLibrary().restyleFolder(
      local?.folder ?? folder,
      name: newName,
      iconId: newIconId,
      customColor: newCustomColor,
      color: newColor,
    ))
        .orThrow();
    return CloudLibraryActionResult.succeeded;
  }

  Future<CloudLibraryActionResult> moveToFolder({
    required String folderID,
    String? parentID,
    LibraryWorkspace? workspace,
  }) async {
    final targetWorkspace = workspace ?? _currentWorkspace;
    if (targetWorkspace == LibraryWorkspace.cloud) {
      final result = await _runCloudAction(
        action: () async {
          await ref.read(convexStrategyRepositoryProvider).moveFolder(
                folderPublicId: folderID,
                parentFolderPublicId: parentID,
              );
          return true;
        },
        source: 'folder:move',
        failureMessage: ref.read(l10nProvider).folderMsgMoveCloudFailed,
        showFailureMessage: true,
      );
      if (!result.didSucceed) return result;

      ref.invalidate(cloudFoldersProvider);
      ref.invalidate(cloudFolderTreeProvider);
      return result;
    }

    final folder = const LocalLibrary().storedFolder(folderID);

    if (folder == null) return CloudLibraryActionResult.succeeded;
    final moved = await const LocalLibrary().moveFolder(folder, parentID);
    if (moved case LibraryWriteFailed(error: final FolderPlaceRefused refused)) {
      AppErrorReporter.reportInfo(
        'A folder move was refused: $refused',
        source: 'folder:move',
      );
      final message = ref.read(l10nProvider).folderMsgMoveFailed;
      Settings.showToast(
        message: message,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
      return CloudLibraryActionResult.failed(message);
    }
    moved.orThrow();
    return CloudLibraryActionResult.succeeded;
  }

  Future<CloudLibraryActionResult> _runCloudAction({
    required Future<bool> Function() action,
    required String source,
    required String failureMessage,
    bool showFailureMessage = false,
  }) async {
    if (refuseCloudChangeWhileOffline(
      ref.read(l10nProvider),
      ref.read(cloudLibraryShowsCopyProvider),
    )) {
      return CloudLibraryActionResult.cancelled;
    }
    return ref.read(cloudLibraryActionReporterProvider).run(
          action: action,
          source: source,
          failureMessage: failureMessage,
          showFailureMessage: showFailureMessage,
          reportAuthenticationFailure: (error, stackTrace) =>
              ref.read(authProvider.notifier).reportConvexUnauthenticated(
                    source: source,
                    error: error,
                    stackTrace: stackTrace,
                  ),
        );
  }

  LibraryWorkspace get _currentWorkspace => ref.read(libraryWorkspaceProvider);

  String? _currentFolderIdForWorkspace(LibraryWorkspace workspace) {
    return switch (workspace) {
      LibraryWorkspace.local => _localCurrentFolderId,
      LibraryWorkspace.cloud => _cloudCurrentFolderId,
      LibraryWorkspace.community => null,
    };
  }

  void _setFolderIdForWorkspace(LibraryWorkspace workspace, String? id) {
    if (workspace == LibraryWorkspace.local) {
      _localCurrentFolderId = id;
      return;
    }
    if (workspace == LibraryWorkspace.community) {
      return;
    }
    _cloudCurrentFolderId = id;
  }

  Future<void> _maybeReportCloudUnauthenticated({
    required String source,
    required Object error,
    required StackTrace stackTrace,
  }) async {
    if (!isConvexUnauthenticatedError(error)) {
      return;
    }

    await ref.read(authProvider.notifier).reportConvexUnauthenticated(
          source: source,
          error: error,
          stackTrace: stackTrace,
        );
  }

  @override
  String? build() {
    ref.listen<LibraryWorkspace>(libraryWorkspaceProvider, (_, workspace) {
      state = _currentFolderIdForWorkspace(workspace);
    });
    return _currentFolderIdForWorkspace(ref.read(libraryWorkspaceProvider));
  }
}

/// [folderId] and every folder below it, each parent before its children.
/// [parentOf] maps every folder to its parent, null at the top level.
List<String> folderAndDescendantIds(
  String folderId,
  Map<String, String?> parentOf,
) {
  final tree = [folderId];
  final seen = {folderId};
  for (var i = 0; i < tree.length; i++) {
    for (final MapEntry(key: id, value: parentId) in parentOf.entries) {
      if (parentId == tree[i] && seen.add(id)) tree.add(id);
    }
  }
  return tree;
}

extension on Iterable<Folder> {
  Folder? get firstOrNull => isEmpty ? null : first;
}
