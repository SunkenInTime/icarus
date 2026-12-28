import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:icarus/strategy/open_seen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/cloud_library_copy.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/update_checker.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/onboarding/launch_intro.dart';
import 'package:icarus/main.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/remote_library_provider.dart';
import 'package:icarus/providers/desktop_update_provider.dart';
import 'package:icarus/providers/folder_provider.dart';
import 'package:icarus/providers/library_export_provider.dart';
import 'package:icarus/providers/library_navigation_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/services/cloud_needs_connection.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/library_export_incomplete.dart';
import 'package:icarus/strategy/strategy_import_export.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/providers/update_status_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/widgets/editor_pictures.dart';
import 'package:icarus/strategy_view.dart';
import 'package:icarus/widgets/context_menu_region.dart';
import 'package:icarus/widgets/desktop_update_dialog.dart';
import 'package:icarus/widgets/dialogs/strategy/create_strategy_dialog.dart';
import 'package:icarus/widgets/dialogs/web_view_dialog.dart';
import 'package:icarus/widgets/dialogs/welcome_tour/welcome_tour_dialog.dart';
import 'package:icarus/widgets/folder_content.dart';
import 'package:icarus/widgets/cloud_outbox_summary_banner.dart';
import 'package:icarus/widgets/library_title_strip.dart';
import 'package:icarus/widgets/folder_edit_dialog.dart';
import 'package:icarus/widgets/ica_drop_target.dart';
import 'package:icarus/widgets/platform_feature_toast.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

class FolderNavigator extends ConsumerStatefulWidget {
  const FolderNavigator({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() =>
      _FolderNavigatorState();
}

class _FolderNavigatorState extends ConsumerState<FolderNavigator> {
  bool _warnedOnce = false;
  bool _hasPromptedUpdateDialog = false;
  bool _sharedWasOpened = false;
  final ShadContextMenuController _backgroundMenuController =
      ShadContextMenuController();

  bool get _isWindowsDesktop =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  @override
  void dispose() {
    _backgroundMenuController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      _followCloudAvailability(ref.read(isCloudWorkspaceAvailableProvider));
      await untilLaunchIntroEnds(ProviderScope.containerOf(context));
      if (!mounted) return;
      if (kIsWeb) unawaited(EditorPictures.decode(context));
      if (!_warnedOnce) {
        _warnedOnce = true;

        await _warnWebView();
      }
      // After the WebView warning, if there was one, so the two never stack.
      if (mounted) unawaited(showWelcomeTourAtLaunch(context));
    });
  }

  Future<void> _warnWebView() async {
    if (kIsWeb) return;
    if (!_isWindowsDesktop) return;
    await warmUpWebViewEnvironment();
    if (!mounted) return;
    if (isWebViewInitialized) return;
    await showShadDialog<void>(
      context: context,
      builder: (context) {
        return const WebViewDialog();
      },
    );
  }

  Future<void> handleImportIca() => _importPicked(
        StrategyImportExportService(ref).importFromFilePicker,
        failureMessage: context.l10n.libraryImportIcaFailed,
        source: 'FolderNavigator.handleImportIca',
      );

  Future<void> handleImportBackup() => _importPicked(
        StrategyImportExportService(ref).importFromFilePicker,
        failureMessage: context.l10n.libraryImportBackupFailed,
        source: 'FolderNavigator.handleImportBackup',
      );

  Future<void> _importPicked(
    Future<ImportBatchResult> Function() import, {
    required String failureMessage,
    required String source,
  }) async {
    if (!ensureFeatureAvailable(ref, PlatformFeature.importFiles)) return;
    final l10n = context.l10n;
    try {
      showImportResult(l10n, await import(), source: source);
    } on NewerVersionImportException catch (error, stackTrace) {
      AppErrorReporter.reportError(
        NewerVersionImportException.userMessage(l10n),
        error: error,
        stackTrace: stackTrace,
        source: source,
      );
    } catch (error, stackTrace) {
      AppErrorReporter.reportError(
        failureMessage,
        error: error,
        stackTrace: stackTrace,
        source: source,
      );
    }
  }

  Future<void> handleExportLibrary() async {
    if (!ensureFeatureAvailable(ref, PlatformFeature.exportFiles)) return;
    final l10n = context.l10n;
    try {
      await ref.read(libraryExportProvider).exportLibrary();
    } on LibraryExportIncomplete catch (error, stackTrace) {
      AppErrorReporter.reportError(
        error.userMessage,
        error: error,
        stackTrace: stackTrace,
        source: 'FolderNavigator.handleExportLibrary',
      );
    } catch (error, stackTrace) {
      AppErrorReporter.reportError(
        l10n.libraryExportFailed,
        error: error,
        stackTrace: stackTrace,
        source: 'FolderNavigator.handleExportLibrary',
      );
    }
  }

  /// Signed in, My Library writes to the cloud. Auth restores after the
  /// first frame, so re-land on the tab's root once the cloud is reachable.
  void _followCloudAvailability(bool available) {
    if (!available) return;
    if (ref.read(libraryTabProvider) != LibraryTab.library) return;
    if (ref.read(libraryWorkspaceProvider) == LibraryWorkspace.cloud) return;
    // On the web a guest's folder is about to move into their account, so
    // staying in it would leave them in a folder that is gone.
    if (ref.read(folderProvider) != null &&
        !ref.read(platformPolicyProvider).isWebBeta) {
      return;
    }
    ref.read(libraryNavigationProvider).showLibrary();
  }

  /// Keeps the tabs' own lists live while another tab is open, so coming back
  /// shows them as they are now instead of loading them again. Only while the
  /// cloud can be browsed: signing out lets them go.
  void _keepTabListsLive(LibraryTab tab) {
    if (!ref.watch(isCloudLibraryBrowsableProvider)) {
      _sharedWasOpened = false;
      return;
    }
    if (tab == LibraryTab.shared) _sharedWasOpened = true;
    // Told from the drop itself, whichever tab is open then.
    ref.listen(cloudDroppedAtProvider, (_, __) {});
    ref.listen(cloudFolderTreeProvider, (_, __) {});
    ref.listen(
      cloudStrategyListProvider(const CloudStrategyListing.owned(null)),
      (_, __) {},
    );
    if (_sharedWasOpened) {
      ref.listen(
        cloudStrategyListProvider(const CloudStrategyListing.shared(null)),
        (_, __) {},
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(
      isCloudWorkspaceAvailableProvider,
      (_, available) => _followCloudAvailability(available),
    );
    ref.listen<AsyncValue<UpdateCheckResult>>(appUpdateStatusProvider,
        (_, next) {
      next.whenData((result) {
        if (!mounted) {
          return;
        }

        if (_hasPromptedUpdateDialog || !result.isUpdateAvailable) {
          return;
        }

        _hasPromptedUpdateDialog = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          UpdateChecker.showUpdateDialog(context, result);
        });
      });
    });

    final desktopUpdateController = ref.watch(desktopUpdateControllerProvider);

    final tab = ref.watch(libraryTabProvider);
    _keepTabListsLive(tab);
    final workspace = ref.watch(libraryWorkspaceProvider);
    final isCloudWorkspace = workspace == LibraryWorkspace.cloud;
    final currentFolderId = ref.watch(folderProvider);
    final currentFolder = currentFolderId != null
        ? isCloudWorkspace
            ? ref.read(folderProvider.notifier).findCloudFolderByID(
                  currentFolderId,
                  ref.watch(cloudAllFoldersProvider).valueOrNull ?? const [],
                )
            : ref
                .read(folderProvider.notifier)
                .findLocalFolderByID(currentFolderId)
        : null;
    final takesNewWork = ref.watch(libraryTakesNewWorkProvider);
    final canCreate = tab == LibraryTab.library &&
        takesNewWork &&
        !ref.watch(libraryWaitsForCloudProvider);

    Future<void> showCreateFolderDialog() async {
      if (_refusedCloudChangeOffline(ref)) return;
      await showDialog<String>(
        context: context,
        builder: (context) {
          return const FolderEditDialog();
        },
      );
    }

    void showCreateDialog() =>
        pickMapAndOpenNewStrategy(ref: ref, context: context);

    return Stack(
      children: [
        Scaffold(
          body: Column(
            children: [
              LibraryTitleStrip(
                onCreateStrategy: takesNewWork ? showCreateDialog : null,
                onCreateFolder: takesNewWork ? showCreateFolderDialog : null,
                onImportIca: handleImportIca,
                onImportBackup: handleImportBackup,
                onExportLibrary: handleExportLibrary,
              ),
              Expanded(
                child: ContextMenuRegion(
                  controller: _backgroundMenuController,
                  items: !canCreate
                      ? const []
                      : [
                          ShadContextMenuItem(
                            leading: const Icon(LucideIcons.folderPlus),
                            onPressed: showCreateFolderDialog,
                            child: Text(context.l10n.libraryCreateFolderMenu),
                          ),
                          ShadContextMenuItem(
                            leading: const Icon(LucideIcons.filePlus),
                            onPressed: showCreateDialog,
                            child: Text(context.l10n.libraryCreateStrategyMenu),
                          ),
                        ],
                  // Tabs are navigation, so the destination appears on the
                  // next frame. FolderContent owns loading transitions after
                  // the selected destination is already visible.
                  child: FolderContent(
                    key: ValueKey('library-tab-body-${tab.name}'),
                    folder: currentFolder,
                    onCreateStrategy: takesNewWork ? showCreateDialog : null,
                  ),
                ),
              ),
            ],
          ),
        ),
        // Cloud sync status floats over the library's corner so it never
        // pushes the grid.
        if (tab != LibraryTab.community)
          const Positioned(
            right: 16,
            bottom: 16,
            child: CloudOutboxSummaryBanner(),
          ),
        if (desktopUpdateController != null)
          DesktopUpdateDialogListener(controller: desktopUpdateController),
      ],
    );
  }
}

bool _refusedCloudChangeOffline(WidgetRef ref) =>
    ref.read(libraryWorkspaceProvider) == LibraryWorkspace.cloud &&
    refuseCloudChangeWhileOffline(
      ref.read(l10nProvider),
      ref.read(cloudLibraryShowsCopyProvider),
    );

/// Pick a map, then go straight to the editor.
Future<void> pickMapAndOpenNewStrategy({
  required WidgetRef ref,
  required BuildContext context,
}) async {
  if (!ref.read(libraryTakesNewWorkProvider)) return;
  if (_refusedCloudChangeOffline(ref)) return;
  final map = await showDialog<MapValue>(
    context: context,
    builder: (context) => const CreateStrategyDialog(),
  );
  if (map == null || !context.mounted) return;
  final asked = ref.read(strategyProvider.notifier).askedByTheUserNow();
  await _createStrategyAndOpen(map, ref: ref, context: context, asked: asked);
}

/// A local strategy paints on the chosen map at once and loads inside the
/// view; a cloud strategy opens once the server has created it.
Future<void> _createStrategyAndOpen(
  MapValue map, {
  required WidgetRef ref,
  required BuildContext context,
  required OpenSeen asked,
}) async {
  final isCloud = ref.read(libraryWorkspaceProvider) == LibraryWorkspace.cloud;
  final l10n = ref.read(l10nProvider);
  final strategies = ref.read(strategyProvider.notifier);
  final StrategyData strategy;
  try {
    strategy = await strategies.createNewStrategy(map: map);
  } catch (_) {
    Settings.showToast(
      message: isCloud
          ? l10n.libraryCreateCloudStrategyFailed
          : l10n.libraryCreateStrategyFailed,
      backgroundColor: Settings.tacticalVioletTheme.destructive,
    );
    return;
  }
  if (!context.mounted) return;

  final EditorPush push;
  if (isCloud) {
    final OpenChange opened;
    try {
      opened = await strategies.openCloud(strategy.id, asked: asked);
    } catch (error, stackTrace) {
      switch (strategies.closeAfterFailedOpen(asked: asked)) {
        case Changed() || GaveWay():
          break;
      }
      AppErrorReporter.reportWarning(
        'Created a cloud strategy but could not open it.',
        source: 'FolderNavigator.createStrategyAndOpen',
        error: error,
        stackTrace: stackTrace,
      );
      Settings.showToast(
        message: l10n.strategyMsgCreatedNotOpened,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
      return;
    }
    switch (opened) {
      case GaveWay():
        return;
      case Changed(:final after):
        if (!context.mounted) return;
        push = StrategyView.open(Navigator.of(context), asked: after);
    }
  } else {
    push = StrategyView.open(
      Navigator.of(context),
      asked: asked,
      initialStrategyId: strategy.id,
      initialStrategyName: strategy.name,
      initialStrategySource: StrategySource.local,
      initialMapValue: strategy.mapData,
    );
  }
  switch (push) {
    case Pushed(:final closed):
      await closed;
    case Refused():
      break;
  }
}

/// Something the user can drag around the library grid.
sealed class GridItem {
  /// The store the item lives in. Drops across stores are refused.
  LibraryWorkspace get store;
}

class FolderItem extends GridItem {
  final Folder folder;
  @override
  final LibraryWorkspace store;

  FolderItem(this.folder, {required this.store});
}

class StrategyItem extends GridItem {
  final String strategyId;
  @override
  final LibraryWorkspace store;

  StrategyItem.local(this.strategyId) : store = LibraryWorkspace.local;

  StrategyItem.cloud(this.strategyId) : store = LibraryWorkspace.cloud;
}
