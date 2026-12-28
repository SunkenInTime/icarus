import 'dart:async';
import 'dart:developer';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/media_bytes_source.dart';
import 'package:icarus/providers/collab/move_to_cloud_provider.dart';
import 'package:icarus/providers/collab/remote_library_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/folder_provider.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/pinned_items_provider.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/services/analytics_service.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/services/cloud_library_action.dart';
import 'package:icarus/services/cloud_needs_connection.dart';
import 'package:icarus/services/cloud_work_sent.dart';
import 'package:icarus/services/image_file_name.dart';
import 'package:icarus/services/strategy_folders.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/local_library_view.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:uuid/uuid.dart';

final strategyLibraryActionsProvider = Provider<StrategyLibraryActions>(
  StrategyLibraryActions.new,
);

sealed class StrategyRenameAnswer {
  const StrategyRenameAnswer();
}

final class StrategyRenamed extends StrategyRenameAnswer {
  const StrategyRenamed();
}

final class StrategyNotRenamed extends StrategyRenameAnswer {
  const StrategyNotRenamed();
}

final class StrategyNotRenamedAndTold extends StrategyRenameAnswer {
  const StrategyNotRenamedAndTold();
}

final class StrategyRenameRefused extends StrategyRenameAnswer {
  const StrategyRenameRefused(this.why);

  final EditRefused why;
}

@visibleForTesting
String autoStrategyName(MapValue map, Iterable<String> existingNames) {
  final base = Maps.displayName(map);
  final taken = existingNames.map((name) => name.trim().toLowerCase()).toSet();
  if (!taken.contains(base.toLowerCase())) return base;
  for (var n = 2;; n++) {
    final candidate = '$base $n';
    if (!taken.contains(candidate.toLowerCase())) return candidate;
  }
}

class StrategyLibraryActions {
  const StrategyLibraryActions(this._ref);

  final Ref _ref;

  void _requireLocalLibrary(String action) {
    if (_ref.read(platformPolicyProvider).allowsLocalLibrary) return;
    throw StateError(
      'Cannot $action a local strategy: the local library is not available '
      'on this platform.',
    );
  }

  bool _refuseCloudChangeOffline() => refuseCloudChangeWhileOffline(
        _ref.read(l10nProvider),
        _ref.read(cloudLibraryShowsCopyProvider),
      );

  bool _selectedWorkspaceIsCloud() {
    return _ref.read(libraryWorkspaceProvider) == LibraryWorkspace.cloud;
  }

  Future<bool> _reportCloudUnauthenticated({
    required String source,
    required Object error,
    required StackTrace stackTrace,
  }) async {
    if (!isConvexUnauthenticatedError(error)) {
      return false;
    }

    await _ref.read(authProvider.notifier).reportConvexUnauthenticated(
          source: source,
          error: error,
          stackTrace: stackTrace,
        );
    return true;
  }

  StrategySettings newStrategySettings() {
    final appPreferences = _ref.read(appPreferencesProvider);
    return StrategySettings(
      agentSize: appPreferences.defaultAgentSizeForNewStrategies,
      abilitySize: appPreferences.defaultAbilitySizeForNewStrategies,
      useNeutralTeamColors:
          appPreferences.defaultNeutralTeamColorsForNewStrategies,
    );
  }

  Future<StrategyData> createNewStrategy({
    required MapValue map,
    String? name,
    bool local = false,
  }) async {
    final isCloud = !local && _selectedWorkspaceIsCloud();
    if (isCloud && _refuseCloudChangeOffline()) {
      throw StateError(cloudNeedsConnectionMessage);
    }
    if (!isCloud) {
      _requireLocalLibrary('create');
      if (_ref.read(libraryWaitsForCloudProvider)) {
        throw StateError('New strategies wait for the cloud library.');
      }
    }
    final existingNames = isCloud
        ? (_ref.read(cloudStrategiesProvider).valueOrNull ?? const [])
            .map((entry) => entry.strategy.name)
        : _ref
            .read(localLibraryViewProvider)
            .strategies
            .value
            .map((strategy) => strategy.name);
    final strategyName = name ?? autoStrategyName(map, existingNames);
    final newID = const Uuid().v4();
    final pageID = const Uuid().v4();
    final defaultThemeProfileId =
        _ref.read(mapThemeProfilesProvider).defaultProfileIdForNewStrategies;
    final defaultSettings = newStrategySettings();
    final newStrategy = StrategyData(
      mapData: map,
      versionNumber: Settings.versionNumber,
      id: newID,
      name: strategyName,
      pages: [
        StrategyPage(
          id: pageID,
          name: "Page 1",
          isAutoNamed: true,
          drawingData: [],
          agentData: [],
          abilityData: [],
          textData: [],
          imageData: [],
          utilityData: [],
          sortIndex: 0,
          isAttack: true,
          settings: defaultSettings,
        )
      ],
      lastEdited: DateTime.now(),
      // ignore: deprecated_member_use_from_same_package
      strategySettings: defaultSettings,
      folderID: local
          ? _ref
              .read(folderProvider.notifier)
              .currentFolderIdForWorkspace(LibraryWorkspace.local)
          : _ref.read(folderProvider),
      themeProfileId: defaultThemeProfileId,
    );

    if (isCloud) {
      try {
        await _ref
            .read(convexStrategyRepositoryProvider)
            .createStrategyWithInitialPage(
              publicId: newID,
              name: strategyName,
              mapData: Maps.mapNames[map] ?? Maps.mapNames[MapValue.ascent]!,
              initialPagePublicId: pageID,
              initialPageName: "Page 1",
              initialPageIsAutoNamed: true,
              initialPageIsAttack: true,
              initialPageSettings: defaultSettings.toJson(),
              folderPublicId: _ref.read(folderProvider),
              themeProfileId: defaultThemeProfileId,
            );
      } catch (error, stackTrace) {
        final handled = await _reportCloudUnauthenticated(
          source: 'strategy:create_new',
          error: error,
          stackTrace: stackTrace,
        );
        if (handled) {
          throw StateError('Cloud authentication required to create strategy.');
        }
        rethrow;
      }
      _ref.invalidate(cloudStrategyListProvider);
      _ref.invalidate(cloudFolderTreeProvider);
      unawaited(AnalyticsService.instance.capture('strategy_created'));
      return newStrategy;
    }

    (await const LocalLibrary().addStrategy(newStrategy)).orThrow();

    unawaited(AnalyticsService.instance.capture('strategy_created'));

    return newStrategy;
  }

  Future<StrategyRenameAnswer> renameLibraryStrategy(
    String strategyID,
    String newName, {
    required StrategySource source,
    bool Function()? isOpenCloudStrategy,
    void Function(String newName)? onRenamed,
  }) async {
    if (source == StrategySource.cloud) {
      if (_refuseCloudChangeOffline()) {
        return const StrategyNotRenamedAndTold();
      }
      try {
        final shell = (isOpenCloudStrategy?.call() ?? false)
            ? _ref.read(remoteEditorSnapshotProvider).valueOrNull?.shell
            : await _ref
                .read(convexStrategyRepositoryProvider)
                .fetchShell(strategyID);
        if (shell == null) return const StrategyNotRenamed();
        await _ref.read(convexStrategyRepositoryProvider).updateStrategyName(
              strategyPublicId: strategyID,
              name: newName,
              expectedRevision: shell.header.revision,
            );
      } catch (error, stackTrace) {
        final handled = await _reportCloudUnauthenticated(
          source: 'strategy:rename',
          error: error,
          stackTrace: stackTrace,
        );
        if (!handled) rethrow;
        return const StrategyNotRenamedAndTold();
      }
      if (isOpenCloudStrategy?.call() ?? false) {
        onRenamed?.call(newName);
        await _ref.read(remoteEditorSnapshotProvider.notifier).refresh();
      } else {
        _ref.invalidate(cloudStrategyListProvider);
      }
      return const StrategyRenamed();
    }

    if (_ref.read(localLibraryViewProvider).strategy(strategyID) == null) {
      log("Strategy with ID $strategyID not found.");
      return const StrategyNotRenamed();
    }
    (await const LocalLibrary().renameStrategy(strategyID, newName)).orThrow();
    onRenamed?.call(newName);
    return const StrategyRenamed();
  }

  Future<void> duplicateStrategy(
    String strategyID, {
    required StrategySource source,
  }) async {
    if (source == StrategySource.cloud) {
      if (_refuseCloudChangeOffline()) return;
      const sourceName = 'strategy:duplicate';
      final reporter = _ref.read(cloudLibraryActionReporterProvider);
      final repository = _ref.read(convexStrategyRepositoryProvider);
      final result = await reporter.run(
        action: () async {
          final RemoteStrategyShell shell;
          try {
            final sameAccount = await sendCloudWork(
              _ref.container.read,
              strategyId: strategyID,
              copy: CloudStrategyCopy.duplicate,
            );
            shell = await repository.fetchShell(strategyID);
            sameAccount();
          } on CloudCopyDeclined {
            return false;
          } on CloudWorkNotSent catch (error) {
            reporter.showMessage(
              cloudStrategyCopyRefusal(
                _ref.read(l10nProvider),
                error,
                CloudStrategyCopy.duplicate,
              ),
            );
            return false;
          }
          try {
            await repository.duplicateStrategy(
              sourceStrategyPublicId: strategyID,
              publicId: const Uuid().v4(),
              name: "${shell.header.name} (Copy)",
              folderPublicId: _ref.read(folderProvider),
            );
          } on Object catch (error) {
            if (!isStrategyTooLargeToDuplicateError(error)) rethrow;
            reporter.showMessage(
              _ref.read(l10nProvider).strategyMsgTooLargeToDuplicate,
            );
            return false;
          }
          return true;
        },
        source: sourceName,
        failureMessage: _ref.read(l10nProvider).strategyMsgDuplicateFailed,
        showFailureMessage: true,
        reportAuthenticationFailure: (error, stackTrace) =>
            _ref.read(authProvider.notifier).reportConvexUnauthenticated(
                  source: sourceName,
                  error: error,
                  stackTrace: stackTrace,
                ),
      );
      if (result.didSucceed) {
        _ref.invalidate(cloudStrategyListProvider);
      }
      return;
    }

    final originalStrategy =
        await const LocalLibrary().readStrategy(strategyID);
    if (originalStrategy == null) {
      log("Original strategy with ID $strategyID not found.");
      _ref.read(cloudLibraryActionReporterProvider).showMessage(
            _ref.read(l10nProvider).strategyMsgDuplicateFailed,
          );
      return;
    }
    final newPages = originalStrategy.pages
        .map((page) => page.copyWith(id: const Uuid().v4()))
        .toList();

    final newID = const Uuid().v4();

    final int missingPictures;
    try {
      missingPictures = await PlacedImageProvider.copyImageFiles(
        fromStrategyID: strategyID,
        toStrategyID: newID,
        pictures: [
          for (final page in originalStrategy.pages) ...[
            for (final image in page.imageData)
              (id: image.pictureId, fileExtension: image.fileExtension),
            for (final link in page.lineUpLinks)
              for (final image in link.images)
                (id: image.id, fileExtension: image.fileExtension),
          ],
        ],
      );
    } on FileSystemException catch (error, stackTrace) {
      AppErrorReporter.reportWarning(
        'Failed to copy the images of a strategy being duplicated.',
        source: 'strategy.duplicate',
        error: error,
        stackTrace: stackTrace,
      );
      try {
        final images = await PlacedImageProvider.getImageFolder(newID);
        await images.parent.delete(recursive: true);
      } on FileSystemException {
        // ignore: empty_catches
      }
      _ref.read(cloudLibraryActionReporterProvider).showMessage(
            _ref.read(l10nProvider).strategyMsgDuplicateImagesFailed,
          );
      return;
    }

    final duplicatedStrategy = StrategyData(
      id: newID,
      name: "${originalStrategy.name} (Copy)",
      mapData: originalStrategy.mapData,
      versionNumber: originalStrategy.versionNumber,
      lastEdited: DateTime.now(),
      folderID: originalStrategy.folderID,
      pages: newPages,
      themeProfileId: originalStrategy.themeProfileId,
      themeOverridePalette: originalStrategy.themeOverridePalette,
    );

    (await const LocalLibrary().addStrategy(duplicatedStrategy)).orThrow();
    if (missingPictures > 0) {
      _ref.read(cloudLibraryActionReporterProvider).showMessage(
            _ref
                .read(l10nProvider)
                .strategyMsgDuplicatedMissingPictures(missingPictures),
          );
    }
  }

  Future<CloudLibraryActionResult> deleteStrategy(
    String strategyID, {
    required StrategySource source,
    Future<void> Function(String)? onDeletedCloud,
    Future<void> Function(String)? onDeletedLocal,
  }) async {
    if (source == StrategySource.cloud) {
      if (_refuseCloudChangeOffline()) {
        return CloudLibraryActionResult.cancelled;
      }
      const sourceName = 'strategy:delete';
      final result = await _ref.read(cloudLibraryActionReporterProvider).run(
            action: () async {
              final shell = await _ref
                  .read(convexStrategyRepositoryProvider)
                  .fetchShell(strategyID);
              await _ref.read(convexStrategyRepositoryProvider).deleteStrategy(
                    strategyPublicId: strategyID,
                    expectedRevision: shell.header.revision,
                  );
              return true;
            },
            source: sourceName,
            failureMessage:
                _ref.read(l10nProvider).strategyMsgDeleteCloudFailed,
            reportAuthenticationFailure: (error, stackTrace) =>
                _ref.read(authProvider.notifier).reportConvexUnauthenticated(
                      source: sourceName,
                      error: error,
                      stackTrace: stackTrace,
                    ),
          );
      if (!result.didSucceed) return result;

      await (onDeletedCloud ?? forgetDeletedCloudStrategy)(strategyID);
      return result;
    }

    if (_ref.read(movingToCloudProvider).contains(strategyID)) {
      return CloudLibraryActionResult.failed(
        _ref.read(l10nProvider).strategyMsgDeleteWhileMoving,
      );
    }
    (await const LocalLibrary().deleteStrategy(strategyID)).orThrow();
    await (onDeletedLocal ?? forgetDeletedLocalStrategy)(strategyID);
    return CloudLibraryActionResult.succeeded;
  }

  Future<void> forgetDeletedLocalStrategy(String strategyID) async {
    await _ref.read(pinnedItemsProvider.notifier).removePin(strategyID);
    if (!_ref.read(imageFilesOnDeviceProvider)) return;

    final directory = await strategyFoldersRoot();

    final customDirectory =
        Directory(strategyFolderPath(directory.path, strategyID));

    // The strategy is already gone, so a file another program holds open
    // must not make its delete look failed.
    try {
      if (!await customDirectory.exists()) return;
      await customDirectory.delete(recursive: true);
    } on FileSystemException catch (error, stackTrace) {
      AppErrorReporter.reportWarning(
        'Failed to delete the image folder of a deleted strategy.',
        source: 'strategy.delete_files',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> forgetDeletedCloudStrategy(String strategyID) async {
    await _ref
        .read(strategyOpQueueProvider.notifier)
        .discardDeletedStrategy(strategyID);
    await _ref
        .read(cloudMediaUploadQueueProvider.notifier)
        .clearJobsForStrategy(strategyID);
    await _ref.read(pinnedItemsProvider.notifier).removePin(strategyID);
    _ref.invalidate(cloudStrategyListProvider);
  }

  Future<CloudLibraryActionResult> moveToFolder({
    required String strategyID,
    required String? parentID,
    required StrategySource source,
  }) async {
    if (source == StrategySource.cloud) {
      if (_refuseCloudChangeOffline()) {
        return CloudLibraryActionResult.cancelled;
      }
      const sourceName = 'strategy:move';
      final result = await _ref.read(cloudLibraryActionReporterProvider).run(
            action: () async {
              final shell = await _ref
                  .read(convexStrategyRepositoryProvider)
                  .fetchShell(strategyID);
              await _ref.read(convexStrategyRepositoryProvider).moveStrategy(
                    strategyPublicId: strategyID,
                    folderPublicId: parentID,
                    expectedRevision: shell.header.revision,
                  );
              return true;
            },
            source: sourceName,
            failureMessage: _ref.read(l10nProvider).strategyMsgMoveCloudFailed,
            showFailureMessage: true,
            reportAuthenticationFailure: (error, stackTrace) =>
                _ref.read(authProvider.notifier).reportConvexUnauthenticated(
                      source: sourceName,
                      error: error,
                      stackTrace: stackTrace,
                    ),
          );
      if (!result.didSucceed) return result;

      _ref.invalidate(cloudStrategyListProvider);
      return result;
    }
    if (_ref.read(localLibraryViewProvider).strategy(strategyID) != null) {
      (await const LocalLibrary().moveStrategy(strategyID, parentID)).orThrow();
      return CloudLibraryActionResult.succeeded;
    } else {
      log("Strategy with ID $strategyID not found.");
      return CloudLibraryActionResult.failed(
        _ref.read(l10nProvider).strategyMsgMoveFailed,
      );
    }
  }
}
