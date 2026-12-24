import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/collab_models.dart' show RemoteEditorSnapshot;
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/cloud_sync_error_text.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/library_store/cloud_sender_provider.dart';
import 'package:icarus/library_store/library_migration_start.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/providers/collab/client_upgrade_required_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/strategy/store_choices.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/strategy_page_source.dart'
    show
        NotOwnedReason,
        StoreOwned,
        storeOwnedProvider,
        viewOnlyBecauseProvider;
import 'package:icarus_library/icarus_library.dart' show Account, LibraryStore;
import 'package:icarus/strategy/store_sync_face.dart';
import 'package:icarus/widgets/store_sync_words.dart';
import 'package:icarus/widgets/client_upgrade_button.dart';
import 'package:icarus/widgets/dialogs/confirm_alert_dialog.dart';
import 'package:icarus/widgets/dialogs/deleted_page_dialog.dart';
import 'package:icarus/widgets/editor_toolbar.dart';
import 'package:icarus/widgets/kept_uploads_notice.dart';
import 'package:icarus/widgets/strategy_save_icon_button.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:icarus/widgets/loading_spinner.dart';

const _glyphSwitchDuration = Duration(milliseconds: 150);

enum _SyncStatus { synced, editing, syncing, offline, attention }

/// The save button of a cloud strategy. Its glyph is the sync state, so the
/// promise that work is on the server has a face without a text chip:
/// synced, editing, syncing, offline, or needs attention.
///
/// Pressing it saves now. When sync needs attention the press opens a popover
/// that explains what happened and offers recovery instead. Conflicts (the
/// server rejected an edit while the local intent was kept) surface as a toast.
/// Unsaved work on a page a teammate deleted asks the user what to do with it.
///
/// Renders nothing for local strategies; [AutoSaveButton] covers those.
class CloudSyncButton extends ConsumerStatefulWidget {
  const CloudSyncButton({super.key, required this.style});

  final EditorToolbarButtonStyle style;

  @override
  ConsumerState<CloudSyncButton> createState() => _CloudSyncButtonState();
}

class _CloudSyncButtonState extends ConsumerState<CloudSyncButton> {
  final ShadPopoverController _popoverController = ShadPopoverController();
  bool _isResolving = false;
  String? _resolutionError;
  bool _showingDeletedPage = false;

  @override
  void initState() {
    super.initState();
    // The editor may have been rebuilt while a deleted page was waiting.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final page = ref.read(strategyPageSessionProvider).deletedPage;
      if (page != null) _showDeletedPage(page);
    });
  }

  Future<void> _showDeletedPage(DeletedPage page) async {
    if (_showingDeletedPage) return;
    _showingDeletedPage = true;
    try {
      await DeletedPageDialog.show(context, page);
    } finally {
      _showingDeletedPage = false;
    }
  }

  @override
  void dispose() {
    _popoverController.dispose();
    super.dispose();
  }

  List<ConflictRow> _drawnRows = const [];
  KeepChoice? _choice;

  Future<void> _handlePressed(_SyncStatus status) async {
    if (status == _SyncStatus.attention) {
      _choice = _popoverController.isOpen ? null : KeepChoice(_drawnRows);
      _popoverController.toggle();
      return;
    }
    await saveStrategyNow(context, ref);
  }

  Future<void> _keep(List<ConflictRow> rows) async {
    if (_isResolving ||
        !(_choice?.shows(ref.read(storeConflictRowsProvider)) ?? false)) {
      return;
    }
    final connected = ref.read(convexConnectionSnapshotProvider);
    setState(() {
      _isResolving = true;
      _resolutionError = null;
    });
    KeepOutcome kept = const KeepInDoubt();
    try {
      kept = await ref.read(storeKeepProvider)(rows);
    } finally {
      if (mounted) _keepAnswered(kept, connected);
    }
  }

  void _keepAnswered(KeepOutcome kept, bool? connected) {
    final l10n = context.l10n;
    if (kept case KeepOutOfScope(:final why)) {
      AppErrorReporter.reportWarning(
        'Put mine back built a change for another page: $why',
        source: 'cloud_sync_button:keep',
      );
    }
    setState(() {
      _isResolving = false;
      _choice = (_choice ?? KeepChoice(_drawnRows))
          .answered(kept, connected: connected ?? false);
      switch (kept) {
        case Kept():
          _popoverController.hide();
        case KeepNotSaved() || KeepOutOfScope():
          _resolutionError = l10n.storeChoiceFailed;
        case KeepInDoubt():
          _resolutionError = l10n.storeChoiceInDoubt;
        case KeepNotYet() || KeepChangedAgain() || KeepGone():
          break;
      }
    });
  }

  Future<void> _storeChoice(
    Future<HeldChoice> Function(
      LibraryStore store,
      Account reader,
      String strategyId,
    ) choose, {
    bool dropsUploadsOfViewer = false,
    StoreOwned? shown,
  }) async {
    final owned = shown ?? ref.read(storeOwnedProvider);
    if (_isResolving || owned == null) return;
    final l10n = context.l10n;
    setState(() {
      _isResolving = true;
      _resolutionError = null;
    });
    final ownership = ref.read(storeOwnedProvider.notifier);
    final uploadQueue = ref.read(cloudMediaUploadQueueProvider.notifier);
    final container = ProviderScope.containerOf(context, listen: false);
    HeldChoice chosen = const ChoiceInDoubt();
    var uploads = UploadsDiscarded.allRemoved;
    try {
      chosen = await ownership.inTurn(
        () => shown == null || _stillShown(shown)
            ? choose(owned.store, owned.reader, owned.strategyId)
            : Future.value(
                const ChoiceNotSaved(
                    'the confirmed strategy or account changed'),
              ),
      );
      if (chosen is ChoiceSaved &&
          dropsUploadsOfViewer &&
          _isViewerOf(owned.strategyId, container)) {
        uploads = UploadsDiscarded.removalFailed;
        uploads = await uploadQueue.discardUnreferencedJobs(
          owned.strategyId,
          accountId: owned.reader.subject,
        );
        if (uploads == UploadsDiscarded.someKept) {
          await tellUploadsKept(
            container,
            l10n,
            owned.store,
            strategyId: owned.strategyId,
            accountId: owned.reader.subject,
          );
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _isResolving = false;
          _resolutionError = switch ((chosen, uploads)) {
            (ChoiceInDoubt(), _) ||
            (_, UploadsDiscarded.removalFailed) =>
              l10n.storeChoiceInDoubt,
            (ChoiceNotSaved(), _) => l10n.storeChoiceFailed,
            (ChoiceSaved() || NothingHeld(), _) => null,
          };
        });
        if (_resolutionError == null) _popoverController.hide();
      }
    }
  }

  bool _readerSignedIn(StoreOwned owned) =>
      ref.read(authProvider).user?.id == owned.reader.subject;

  bool _stillShown(StoreOwned shown) {
    final now = ref.read(storeOwnedProvider);
    return now != null &&
        now.strategyId == shown.strategyId &&
        now.reader == shown.reader &&
        _readerSignedIn(shown);
  }

  Future<void> _discardOnConfirm({
    required String title,
    required String body,
    required Future<HeldChoice> Function(
      LibraryStore store,
      Account reader,
      String strategyId,
    ) discard,
    bool dropsUploadsOfViewer = false,
  }) async {
    final shown = ref.read(storeOwnedProvider);
    if (shown == null) return;
    if (!_readerSignedIn(shown)) {
      Settings.showToast(
        message: ref.read(authProvider).user == null
            ? context.l10n.storeDiscardSignInAgain
            : context.l10n.storeDiscardOtherAccount,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
      return;
    }
    final notSaved = context.l10n.storeChoiceFailed;
    final confirmed = await ConfirmAlertDialog.show(
      context: context,
      title: title,
      content: body,
      confirmText: context.l10n.commonDiscard,
      isDestructive: true,
    );
    if (!confirmed) return;
    if (!mounted) {
      Settings.showToast(
        message: notSaved,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
      return;
    }
    await _storeChoice(
      discard,
      dropsUploadsOfViewer: dropsUploadsOfViewer,
      shown: shown,
    );
  }

  Future<void> _discardSetAside(int setAside) => _discardOnConfirm(
        title: context.l10n.storeDiscardSetAsideTitle,
        body: context.l10n.storeDiscardSetAsideBody(setAside),
        discard: (store, reader, strategyId) => discardSetAside(
          store,
          reader,
          strategyId,
          confirmed: setAside,
        ),
        dropsUploadsOfViewer: true,
      );

  Future<void> _discardPageBack(int pageBack) => _discardOnConfirm(
        title: context.l10n.storeDiscardChangesTitle,
        body: context.l10n.storeDiscardPageBackBody(pageBack),
        discard: (store, reader, strategyId) => discardPageBack(
          store,
          reader,
          strategyId,
          confirmed: pageBack,
        ),
      );

  Future<void> _discardViewOnly(int givesUp) => _discardOnConfirm(
        title: context.l10n.storeDiscardChangesTitle,
        body: context.l10n.storeDiscardViewOnlyBody(givesUp),
        discard: (store, reader, strategyId) => giveUpHeldWork(
          store,
          reader,
          strategyId,
          confirmed: givesUp,
        ),
        dropsUploadsOfViewer: true,
      );

  static bool _isViewerOf(String strategyId, ProviderContainer container) =>
      switch (container.read(remoteEditorSnapshotProvider)) {
        AsyncData(value: RemoteEditorSnapshot(:final header)) =>
          header.publicId == strategyId && header.role == 'viewer',
        _ => false,
      };

  void _askServerAgain() {
    _popoverController.hide();
    final strategyId = ref.read(strategyProvider).strategyId;
    if (strategyId != null) ref.read(askServerAgainProvider)(strategyId);
  }

  Future<void> _retryPictures() async {
    if (_isResolving) return;
    setState(() {
      _isResolving = true;
      _resolutionError = null;
    });
    _popoverController.hide();
    try {
      await ref
          .read(cloudMediaUploadQueueProvider.notifier)
          .retryNow(ignoreBackoff: true);
    } finally {
      if (mounted) setState(() => _isResolving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = ref.watch(strategyProvider.select((state) => state.source));
    ref.listen(strategyPageSessionProvider.select((state) => state.deletedPage),
        (previous, next) {
      if (next != null && previous == null) _showDeletedPage(next);
    });

    if (source != StrategySource.cloud) {
      return const SizedBox.shrink();
    }

    final saveState = ref.watch(strategySaveStateProvider);
    // Work that may not be on this device outranks the refusal: its own
    // recovery shows, and nothing offers to throw the session away.
    final upgradeRequired = ref.watch(clientUpgradeRequiredProvider) &&
        !ref.watch(cloudWorkDurabilityUncertainProvider);
    final opQueueState = ref.watch(strategyOpQueueProvider);
    final mediaQueueState = ref.watch(cloudMediaUploadQueueProvider);
    final activeStrategyId = ref.watch(
      strategyProvider.select((state) => state.strategyId),
    );
    final hasOtherStrategyWork = opQueueState.accountOutbox.strategies.values
            .any((summary) => summary.strategyPublicId != activeStrategyId) ||
        mediaQueueState.jobs.any(
          (job) => job.strategyPublicId != activeStrategyId,
        );
    final hasOtherStrategyAttention =
        opQueueState.accountOutbox.strategies.values.any((summary) =>
                summary.strategyPublicId != activeStrategyId &&
                summary.needsAttention) ||
            mediaQueueState.jobs.any(
              (job) => job.strategyPublicId != activeStrategyId && job.isFailed,
            );
    final hasActiveStrategyAttention = opQueueState.needsAttention ||
        (opQueueState.accountOutbox.strategies[activeStrategyId]
                ?.needsAttention ??
            false) ||
        saveState.cloudSyncError != null ||
        saveState.mediaSyncErrorCount > 0 ||
        mediaQueueState.jobs.any(
          (job) => job.strategyPublicId == activeStrategyId && job.isFailed,
        );
    final status = switch (ref.watch(cloudSyncStatusProvider)) {
      CloudSyncStatus.synced => _SyncStatus.synced,
      CloudSyncStatus.editing => _SyncStatus.editing,
      CloudSyncStatus.syncing => _SyncStatus.syncing,
      CloudSyncStatus.offline => _SyncStatus.offline,
      CloudSyncStatus.attention => _SyncStatus.attention,
    };

    final storeStopped = ref.watch(libraryStoreStoppedProvider) != null;
    final storeRetrying = ref.watch(libraryStoreRetryingProvider);
    final shownCopy = ref.watch(editorShownCopyProvider);
    final waiting = ref.watch(openStrategyUnsentChangesProvider);
    final pageUnheard = ref.watch(
      shownPageListeningProvider.select((listening) => listening.onChip),
    );
    final strategyUnheard = ref.watch(
      strategyListeningProvider.select((listening) => listening.onChip),
    );
    final unheard = strategyUnheard
        ? context.l10n.syncButtonStrategyUnheardTooltip
        : pageUnheard
            ? context.l10n.syncButtonPageUnheardTooltip
            : null;
    final storeFace = ref.watch(storeSyncFaceProvider);
    final owned = ref.watch(storeOwnedProvider);
    final givesUp = owned == null
        ? 0
        : switch (ref.watch(storeHeldFromServerProvider((
            strategyId: owned.strategyId,
            accountId: owned.reader.subject,
          )))) {
            AsyncData(:final value) => value,
            _ => null,
          };
    ref.listen(storeConflictRowsProvider, (_, next) {
      if (_choice case final choice? when !choice.shows(next)) {
        _popoverController.hide();
        setState(() => _choice = null);
      }
    });
    final conflictRows = _drawnRows = ref.watch(storeConflictRowsProvider);
    ref.watch(storeUndoBlockedProvider);
    ref.watch(storeWorkPagesProvider);
    final syncTooltip = storeFace != null
        ? _storeTooltip(
            context,
            storeFace,
            saveState.lastPersistedAt,
            shownCopy: shownCopy,
            unheard: unheard,
          )
        : storeStopped
            ? context.l10n.storeSavingStoppedTooltip
            : status == _SyncStatus.offline && shownCopy != null
                ? _copyTooltip(context, shownCopy.copiedAt, waiting: waiting)
                : _tooltip(
                    context.l10n,
                    status,
                    saveState.lastPersistedAt,
                    waiting: waiting,
                    unheard: unheard,
                  );
    // The editor carries no status chips, so a viewer learns here why their
    // edits do not stick.
    final tellsViewOnly =
        storeFace is HeldForYou && storeFace.leading == HeldFor.viewOnly;
    final storeRefused = switch (ref.watch(libraryStoreProvider)) {
      LibraryStoreRefused() || LibraryStoreTooSmall() => true,
      _ => false,
    };
    final l10n = context.l10n;
    final viewOnlyLine = switch (ref.watch(viewOnlyBecauseProvider)) {
      null => null,
      _ when status == _SyncStatus.attention || storeStopped =>
        l10n.syncButtonViewOnlyTooltip(syncTooltip),
      NotOwnedReason.storeNotReady when storeRefused =>
        l10n.saveButtonViewOnlyTooltip,
      final reason => switch (viewOnlyReasonWords(l10n, reason)) {
          final words? => l10n.syncButtonViewOnlyTooltip(words),
          null => null,
        },
    };
    final tooltip = viewOnlyLine ??
        (ref.watch(lastKnownCloudRoleProvider) == 'viewer' && !tellsViewOnly
            ? l10n.syncButtonViewOnlyTooltip(syncTooltip)
            : syncTooltip);
    final foreground = status == _SyncStatus.attention
        ? Settings.tacticalVioletTheme.destructive
        : null;
    return ShadPopover(
      controller: _popoverController,
      padding: const EdgeInsets.all(14),
      anchor: const ShadAnchor(
        offset: Offset(0, 8),
        childAlignment: Alignment.topLeft,
        overlayAlignment: Alignment.bottomLeft,
      ),
      popover: (context) => _SyncStatusPopover(
        status: status,
        upgradeRequired: upgradeRequired,
        storeStopped: storeStopped,
        storeFace: storeFace,
        storeRetrying: storeRetrying,
        onTryStoreAgain: ref.read(tryStoreAgainProvider),
        saveState: saveState,
        hasOtherStrategyWork: hasOtherStrategyWork,
        hasOtherStrategyAttention: hasOtherStrategyAttention,
        hasActiveStrategyAttention: hasActiveStrategyAttention,
        isResolving: _isResolving,
        resolutionError: _resolutionError,
        onRetryPictures: _retryPictures,
        onAskServerAgain: _askServerAgain,
        onDiscardMine: () => _storeChoice(discardMine),
        onDiscardPageBack: _discardPageBack,
        onDiscardSetAside: _discardSetAside,
        givesUp: givesUp,
        canDuplicate: activeStrategyId != null &&
            ref.watch(openedMayDuplicateProvider(activeStrategyId)),
        onDiscardViewOnly: _discardViewOnly,
        offer: keepOfferOf(
          _choice ?? KeepChoice(conflictRows),
          ref.watch(storeHeldGoneProvider).valueOrNull ?? const {},
        ),
        onKeep: (rows) => _keep(rows),
        onGoToPage: (pageId) {
          _popoverController.hide();
          unawaited(ref
              .read(strategyPageSessionProvider.notifier)
              .setActivePageAnimated(
                pageId,
                direction: PageTransitionDirection.forward,
              ));
        },
      ),
      child: EditorToolbarButton(
        key: ValueKey('cloud-sync-button-${status.name}'),
        style: widget.style,
        tooltip: tooltip,
        semanticsLabel: tooltip,
        foregroundColor: foreground,
        onPressed: () => _handlePressed(status),
        icon: AnimatedSwitcher(
          duration: _glyphSwitchDuration,
          switchInCurve: Settings.easeOut,
          switchOutCurve: Settings.easeOut.flipped,
          child: _glyph(status, foreground),
        ),
      ),
    );
  }

  Widget _glyph(_SyncStatus status, Color? color) {
    // Lucide's cloud sits low in its box and reads smaller than the upload
    // and camera glyphs beside it, so it gets 2px more.
    final size = widget.style.iconSize + 2;
    switch (status) {
      case _SyncStatus.synced:
        return Icon(
          LucideIcons.cloudCheck200,
          key: const ValueKey('synced'),
          size: size,
          color: color,
        );
      case _SyncStatus.editing:
        return Icon(
          LucideIcons.cloudUpload200,
          key: const ValueKey('editing'),
          size: size,
          color: color,
        );
      case _SyncStatus.syncing:
        return SizedBox(
          key: const ValueKey('syncing'),
          width: size - 4,
          height: size - 4,
          child: LoadingSpinner(
            strokeWidth: 1.8,
            color: color ?? Settings.tacticalVioletTheme.mutedForeground,
          ),
        );
      case _SyncStatus.offline:
        return Icon(
          LucideIcons.cloudOff200,
          key: const ValueKey('offline'),
          size: size,
          color: color,
        );
      case _SyncStatus.attention:
        return Icon(
          LucideIcons.cloudAlert200,
          key: const ValueKey('attention'),
          size: size,
          color: color,
        );
    }
  }

  /// Offline while the editor draws this computer's copy: how old the copy
  /// is, with the date in front when it isn't from today, and how many
  /// changes wait to be sent (see offlineSyncLabel).
  static String _copyTooltip(
    BuildContext context,
    DateTime? copiedAt, {
    required int waiting,
  }) {
    final l10n = context.l10n;
    if (copiedAt == null) return l10n.syncButtonOfflineCopyTooltip(waiting);
    final localizations = MaterialLocalizations.of(context);
    final local = copiedAt.toLocal();
    final now = DateTime.now();
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final sameDay = local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
    final when = sameDay
        ? time
        : l10n.syncButtonCopyDateTime(
            localizations.formatShortMonthDay(local),
            time,
          );
    return l10n.syncButtonOfflineCopyFromTooltip(when, waiting);
  }

  static String _storeTooltip(
    BuildContext context,
    StoreSyncFace face,
    DateTime? lastSynced, {
    required ({DateTime? copiedAt})? shownCopy,
    required String? unheard,
  }) {
    final l10n = context.l10n;
    return switch (face) {
      AllOnServer() => _tooltip(
          l10n,
          _SyncStatus.synced,
          lastSynced,
          waiting: 0,
          unheard: unheard,
        ),
      StillTyping() => l10n.syncButtonEditNotSynced,
      SendingWork() => l10n.syncButtonSyncingTooltip,
      AnswerUnknown() => l10n.storeSyncAnswerUnknownTooltip,
      AwaitingRead() => l10n.storeSyncAwaitingReadTooltip,
      CannotTellYet() => l10n.storeSyncCheckingTooltip,
      WaitingOffline(:final changes) => shownCopy != null
          ? _copyTooltip(context, shownCopy.copiedAt, waiting: changes)
          : offlineSyncLabel(l10n, changes),
      ServerBehind() => l10n.storeSyncServerBehindTitle,
      SavingStopped() => l10n.storeSavingStoppedTooltip,
      SendingStopped() => l10n.storeSendingStoppedTooltip,
      HeldForYou(:final leading) =>
        l10n.storeSyncHeldTooltip(heldReasonWords(l10n, leading)),
    };
  }

  /// One line, what the glyph means and what a press will do.
  static String _tooltip(
    AppLocalizations l10n,
    _SyncStatus status,
    DateTime? lastSynced, {
    required int waiting,
    required String? unheard,
  }) {
    switch (status) {
      case _SyncStatus.synced when unheard != null:
        return unheard;
      case _SyncStatus.synced:
        return lastSynced == null
            ? l10n.syncButtonSyncedTooltip
            : l10n.syncButtonSyncedAtTooltip(
                _SyncStatusPopover._formatTime(lastSynced),
              );
      case _SyncStatus.editing:
        return l10n.syncButtonEditNotSynced;
      case _SyncStatus.syncing:
        return l10n.syncButtonSyncingTooltip;
      case _SyncStatus.offline:
        return offlineSyncLabel(l10n, waiting);
      case _SyncStatus.attention:
        return l10n.syncButtonNeedsAttention;
    }
  }
}

String? viewOnlyReasonWords(AppLocalizations l10n, NotOwnedReason? reason) =>
    switch (reason) {
      NotOwnedReason.storeNotReady => l10n.syncButtonViewOnlyLibraryNotOpen,
      NotOwnedReason.notOnThisDevice => l10n.syncButtonViewOnlyGoOnline,
      NotOwnedReason.linkView || NotOwnedReason.cannotEdit || null => null,
    };

class _SyncStatusPopover extends StatelessWidget {
  const _SyncStatusPopover({
    required this.status,
    required this.upgradeRequired,
    required this.storeStopped,
    required this.storeFace,
    required this.storeRetrying,
    required this.onTryStoreAgain,
    required this.saveState,
    required this.hasOtherStrategyWork,
    required this.hasOtherStrategyAttention,
    required this.hasActiveStrategyAttention,
    required this.isResolving,
    required this.resolutionError,
    required this.onRetryPictures,
    required this.onAskServerAgain,
    required this.onDiscardMine,
    required this.onDiscardPageBack,
    required this.onDiscardSetAside,
    required this.givesUp,
    required this.canDuplicate,
    required this.onDiscardViewOnly,
    required this.offer,
    required this.onKeep,
    required this.onGoToPage,
  });

  final _SyncStatus status;

  /// The server refuses this build. Nothing here can fix that, so the
  /// popover says so and offers only the reload or update that can.
  final bool upgradeRequired;
  final bool storeStopped;

  final StoreSyncFace? storeFace;
  final bool storeRetrying;
  final Future<void> Function() onTryStoreAgain;
  final StrategySaveState saveState;

  final bool hasOtherStrategyWork;
  final bool hasOtherStrategyAttention;
  final bool hasActiveStrategyAttention;
  final bool isResolving;
  final String? resolutionError;
  final Future<void> Function() onRetryPictures;
  final VoidCallback onAskServerAgain;
  final Future<void> Function() onDiscardMine;
  final Future<void> Function(int pageBack) onDiscardPageBack;
  final Future<void> Function(int setAside) onDiscardSetAside;
  final int? givesUp;
  final bool canDuplicate;
  final Future<void> Function(int givesUp) onDiscardViewOnly;
  final KeepOffer offer;
  final Future<void> Function(List<ConflictRow> rows) onKeep;
  final void Function(String pageId) onGoToPage;
  @override
  Widget build(BuildContext context) {
    if (upgradeRequired) {
      return ClientUpgradeNotice(
        buttonSize: ShadButtonSize.sm,
        builder: (context, message, action) => _layout(
          context,
          explanation: message,
          actions: action == null
              ? null
              : Align(alignment: Alignment.centerRight, child: action),
        ),
      );
    }
    final l10n = context.l10n;
    if (storeStopped) {
      return _layout(
        context,
        explanation: l10n.storeSavingStoppedBody,
        actions: Align(
          alignment: Alignment.centerRight,
          child: ShadButton(
            size: ShadButtonSize.sm,
            expands: false,
            onPressed: storeRetrying ? null : onTryStoreAgain,
            child: Text(l10n.commonTryAgain),
          ),
        ),
      );
    }
    if (storeFace case final face?) {
      return _layout(
        context,
        explanation: switch (face) {
          HeldForYou(:final held) => [
              storeSyncExplanation(
                l10n,
                face,
                offered: offer.kinds,
                givesUp: heldActionsOf(held, givesUp: givesUp)
                    .contains(HeldAction.discardViewOnly),
                canDuplicate: canDuplicate,
              ),
              if (held.containsKey(HeldFor.conflict) &&
                  held.containsKey(HeldFor.unsentConflict))
                l10n.storeHeldBothConflicts,
              for (final note in offer.notes)
                switch (note) {
                  KeepNote.itemGone => l10n.storeHeldItemGone,
                  KeepNote.changedAgainAfter => l10n.storeHeldChangedAgainAfter,
                  KeepNote.someKeepable => l10n.storeHeldSomeKeepable,
                  KeepNote.onOtherPage => l10n.storeHeldOnOtherPage,
                  KeepNote.notYet => l10n.storeKeepNotYet,
                  KeepNote.notYetOffline => l10n.storeKeepNotYetOffline,
                  KeepNote.changedAgain => l10n.storeKeepChangedAgain,
                },
            ].join(l10n.commonSentenceSpace),
          _ => storeSyncExplanation(l10n, face),
        },
        actions: switch (face) {
          ServerBehind() when !kIsWeb => Align(
              alignment: Alignment.centerRight,
              child: ShadButton(
                size: ShadButtonSize.sm,
                expands: false,
                onPressed: onAskServerAgain,
                child: Text(l10n.syncButtonRetrySync),
              ),
            ),
          HeldForYou(:final held)
              when heldActionsOf(held, givesUp: givesUp).isNotEmpty =>
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final action in heldActionsOf(held, givesUp: givesUp))
                  switch (action) {
                    HeldAction.discardMine ||
                    HeldAction.dontSend =>
                      ShadButton.secondary(
                        size: ShadButtonSize.sm,
                        expands: false,
                        onPressed: isResolving ? null : onDiscardMine,
                        child: Text(action == HeldAction.discardMine
                            ? l10n.syncButtonDiscardMine
                            : l10n.syncButtonDontSend),
                      ),
                    HeldAction.discardPageBack => ShadButton.secondary(
                        key: const ValueKey('page-back-discard'),
                        size: ShadButtonSize.sm,
                        expands: false,
                        onPressed: isResolving
                            ? null
                            : () => onDiscardPageBack(
                                  held[HeldFor.pageBack] ?? 0,
                                ),
                        child: Text(l10n.deletedPageDiscardChanges),
                      ),
                    HeldAction.discardViewOnly => ShadButton.secondary(
                        key: const ValueKey('view-only-discard'),
                        size: ShadButtonSize.sm,
                        expands: false,
                        onPressed: isResolving
                            ? null
                            : () => onDiscardViewOnly(givesUp ?? 0),
                        child: Text(l10n.deletedPageDiscardChanges),
                      ),
                    HeldAction.discardSetAside => ShadButton.secondary(
                        key: const ValueKey('replaced-discard'),
                        size: ShadButtonSize.sm,
                        expands: false,
                        onPressed: isResolving
                            ? null
                            : () => onDiscardSetAside(
                                  held[HeldFor.replaced] ?? 0,
                                ),
                        child: Flexible(
                          child: Text(
                            l10n.syncButtonDiscardSetAside,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    HeldAction.retryPictures => ShadButton(
                        size: ShadButtonSize.sm,
                        expands: false,
                        onPressed: isResolving ? null : onRetryPictures,
                        child: Text(l10n.syncButtonRetrySync),
                      ),
                  },
                if (offer.goToPage case final pageId?)
                  ShadButton(
                    size: ShadButtonSize.sm,
                    expands: false,
                    onPressed: isResolving ? null : () => onGoToPage(pageId),
                    child: Text(l10n.syncButtonGoToPage),
                  ),
                if (offer.button != KeepButton.none)
                  ShadButton(
                    size: ShadButtonSize.sm,
                    expands: false,
                    onPressed: isResolving || !offer.enabled
                        ? null
                        : () => onKeep(offer.rows),
                    child: Text(switch (offer.button) {
                      KeepButton.putMineBack => l10n.syncButtonPutMineBack,
                      KeepButton.sendMine ||
                      KeepButton.none =>
                        l10n.syncButtonSendMine,
                    }),
                  ),
              ],
            ),
          _ => null,
        },
      );
    }
    final acts = status == _SyncStatus.attention &&
        (!hasOtherStrategyAttention || hasActiveStrategyAttention);
    return _layout(
      context,
      explanation: _explanation(l10n),
      actions: acts
          ? Align(
              alignment: Alignment.centerRight,
              child: ShadButton(
                size: ShadButtonSize.sm,
                expands: false,
                onPressed: isResolving ? null : onRetryPictures,
                child: Text(l10n.syncButtonRetrySync),
              ),
            )
          : null,
    );
  }

  Widget _layout(
    BuildContext context, {
    required String explanation,
    required Widget? actions,
  }) {
    final theme = ShadTheme.of(context);
    final l10n = context.l10n;
    final lastSynced = switch (storeFace) {
      HeldForYou(:final held) when held.containsKey(HeldFor.stoppedHere) =>
        null,
      _ => saveState.lastPersistedAt,
    };

    // Text alignment is inherited from the editor, which centers, so pin it
    // here; the column's own alignment does not reach inside the Texts.
    return DefaultTextStyle.merge(
      textAlign: TextAlign.start,
      child: SizedBox(
        width: 260,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _title(l10n),
              style: theme.textTheme.small.copyWith(
                color: theme.colorScheme.foreground,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              explanation,
              style: theme.textTheme.small.copyWith(
                color: theme.colorScheme.mutedForeground,
                height: 1.35,
              ),
            ),
            if (resolutionError != null) ...[
              const SizedBox(height: 8),
              Text(
                resolutionError!,
                style: theme.textTheme.small.copyWith(
                  color: theme.colorScheme.destructive,
                  height: 1.35,
                ),
              ),
            ],
            if (lastSynced != null) ...[
              const SizedBox(height: 8),
              Text(
                l10n.syncButtonLastSyncedAt(_formatTime(lastSynced)),
                style: theme.textTheme.small.copyWith(
                  color: theme.colorScheme.mutedForeground,
                  fontSize: 11,
                ),
              ),
            ],
            if (actions != null) ...[
              const SizedBox(height: 12),
              actions,
            ],
          ],
        ),
      ),
    );
  }

  String _title(AppLocalizations l10n) {
    if (storeStopped) return l10n.storeSavingStoppedTitle;
    if (storeFace case SendingStopped()) {
      return l10n.storeSendingStoppedTitle;
    }
    if (storeFace case AnswerUnknown()) {
      return l10n.storeSyncAnswerUnknownTooltip;
    }
    if (storeFace case CannotTellYet()) return l10n.storeSyncCheckingTooltip;
    if (storeFace case ServerBehind()) return l10n.storeSyncServerBehindTitle;
    if (storeFace case AwaitingRead()) return l10n.storeSyncAwaitingReadTooltip;
    switch (status) {
      case _SyncStatus.synced:
        return l10n.syncButtonSyncedTitle;
      case _SyncStatus.editing:
        return l10n.syncButtonEditNotSynced;
      case _SyncStatus.syncing:
        return l10n.syncButtonSyncingTitle;
      case _SyncStatus.offline:
        return l10n.syncButtonOfflineTitle;
      case _SyncStatus.attention:
        return l10n.syncButtonNeedsAttention;
    }
  }

  String _explanation(AppLocalizations l10n) {
    switch (status) {
      case _SyncStatus.synced:
        return l10n.syncButtonSyncedExplanation;
      case _SyncStatus.editing:
        return l10n.syncButtonEditingExplanation;
      case _SyncStatus.syncing:
        return hasOtherStrategyWork
            ? l10n.syncButtonSyncingOtherExplanation
            : l10n.syncButtonSyncingExplanation;
      case _SyncStatus.offline:
        return l10n.syncButtonOfflineExplanation;
      case _SyncStatus.attention:
        if (!hasOtherStrategyAttention) return _attentionExplanation(l10n);
        if (hasActiveStrategyAttention) {
          return '${_attentionExplanation(l10n)}${l10n.commonSentenceSpace}'
              '${l10n.syncButtonOtherStrategyAlsoNeedsAttention}';
        }
        return l10n.syncButtonOtherStrategyNeedsAttention;
    }
  }

  String _attentionExplanation(AppLocalizations l10n) {
    final mediaErrors = saveState.mediaSyncErrorCount;
    final error = saveState.cloudSyncError;
    return [
      if (error != null) friendlyCloudSyncError(l10n, error),
      if (mediaErrors > 0) l10n.syncButtonImagesFailed(mediaErrors),
      if (error == null && mediaErrors == 0) l10n.syncButtonChangesNotSent,
      l10n.syncButtonRetryHint,
    ].join(l10n.commonSentenceSpace);
  }

  static String _formatTime(DateTime time) {
    final hour = time.hour.toString().padLeft(2, '0');
    final minute = time.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }
}
