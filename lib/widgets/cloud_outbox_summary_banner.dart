import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/collab/move_to_cloud_provider.dart';
import 'package:icarus/collab/replay_capture_record.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/library_store/cloud_sender_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/client_upgrade_required_provider.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/remote_library_provider.dart';
import 'package:icarus/providers/collab/replay_capture_queue_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/widgets/store_sync_words.dart';
import 'package:icarus/strategy_view.dart';
import 'package:icarus/widgets/app_scrollbar.dart';
import 'package:icarus/widgets/client_upgrade_button.dart';
import 'package:icarus/widgets/overflow_tooltip_text.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:icarus/strategy/open_seen.dart';

class CloudOutboxSummaryBanner extends ConsumerWidget {
  const CloudOutboxSummaryBanner({super.key, this.onOpenStrategy});

  static const _windowShareLeftToTheLibrary = 0.5;

  final ValueChanged<String>? onOpenStrategy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(libraryWorkspaceProvider) != LibraryWorkspace.cloud) {
      return const SizedBox.shrink();
    }
    final opQueue = ref.watch(strategyOpQueueProvider);
    final oldOutbox = opQueue.stillMoving;
    // A strategy moving from this device shows its uploads on its own tile,
    // and its cloud copy can't be opened until the move ends.
    final moving = ref.watch(movingToCloudProvider);
    final mediaQueueState = ref.watch(cloudMediaUploadQueueProvider);
    final mediaJobs = [
      for (final job in mediaQueueState.jobs)
        if (!moving.contains(job.strategyPublicId)) job,
    ];
    final auth = ref.watch(authProvider);
    final strategyNames = ref.watch(cloudStrategyNamesProvider);
    final connected = ref.watch(convexConnectionProvider).valueOrNull ?? true;
    final captureQueue = ref.watch(replayCaptureQueueProvider);
    final captures =
        captureQueue.forAccount(ref.watch(cloudMediaAccountIdProvider));
    final failedCaptures = [
      for (final capture in captures)
        if (captureQueue.needsUser(capture)) capture,
    ];
    final retryableCaptures = [
      for (final capture in failedCaptures)
        if (captureQueue.stuck.containsKey(capture.id) ||
            capture.failure == CaptureFailureKind.refused)
          capture.id,
    ];
    final storeWork = ref.watch(storeAccountWorkProvider);
    final unreadable = opQueue.loadIssues.isNotEmpty ||
        mediaQueueState.loadIssues.isNotEmpty ||
        captureQueue.unreadable > 0;
    final sendingStopped = ref.watch(storeSendingStoppedProvider) ||
        (unreadable && ref.watch(senderRunProvider) is SenderStopped);
    final storeHeld = {
      for (final work in storeWork)
        if (work.ahead case final StoreNeedsUser held) work.strategyId: held,
    };
    final storeRows = {
      for (final work in storeWork)
        if (sendingStopped || work.ahead is StoreNeedsUser)
          work.strategyId: work,
    };
    final strategyIds = <String>{
      ...oldOutbox.strategies.keys,
      for (final work in storeWork) work.strategyId,
      for (final job in mediaJobs) job.strategyPublicId,
      for (final capture in captures) capture.strategyId,
    };
    final workCount = oldOutbox.workCount +
        mediaJobs.length +
        captures.length +
        storeWork.fold<int>(
          0,
          (sum, work) =>
              sum +
              switch (work.ahead) {
                StoreSending(:final ops) || StoreNeedsUser(:final ops) => ops,
                StoreMatchesServer() || StoreUnverified() => 0,
              },
        );
    final failedMediaByStrategy = <String, int>{};
    for (final job in mediaJobs.where((job) => job.isFailed)) {
      failedMediaByStrategy.update(
        job.strategyPublicId,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    final attentionIds = <String>{
      for (final summary in oldOutbox.strategies.values)
        if (sendingStopped || summary.needsAttention) summary.strategyPublicId,
      ...failedMediaByStrategy.keys,
      ...storeRows.keys,
    };
    // Unsent changes to strategies the server no longer has: never sent,
    // only discarded (each is a separate action below).
    final deletedStrategies = oldOutbox.deletedStrategies;
    final deletedChangeCount =
        deletedStrategies.values.fold<int>(0, (total, count) => total + count);
    final unconfirmed = !opQueue.durableLoaded ||
        opQueue.hasDurabilityFailure ||
        !mediaQueueState.durableLoaded ||
        mediaQueueState.durabilityError != null;
    final authBlocked = workCount > 0 &&
        (auth.hasActiveAuthIncident || !auth.isConvexUserReady);
    // The server refuses this build, so none of the work is being sent. Work
    // that may not be on this device still outranks it.
    final heldForUpgrade = workCount > 0 &&
        !unconfirmed &&
        ref.watch(clientUpgradeRequiredProvider);
    final l10n = context.l10n;
    if (workCount == 0 &&
        storeHeld.isEmpty &&
        !unconfirmed &&
        deletedStrategies.isEmpty) {
      if (!unreadable) return const SizedBox.shrink();
      return _card(
        context,
        icon: LucideIcons.info,
        needsAttention: false,
        connected: connected,
        title: l10n.outboxBannerUnreadableTitle,
        detail: l10n.outboxBannerUnreadableDetail,
        actions: const [],
      );
    }
    String withUnreadable(String detail) => unreadable
        ? '$detail${l10n.commonSentenceSpace}'
            '${l10n.outboxBannerUnreadableDetail}'
        : detail;
    if (heldForUpgrade) {
      return ClientUpgradeNotice(
        buttonSize: ShadButtonSize.sm,
        builder: (context, message, action) => _card(
          context,
          needsAttention: true,
          connected: connected,
          title: l10n.outboxBannerUpgradeTitle,
          detail: withUnreadable(
            l10n.outboxBannerUpgradeDetail(workCount, message),
          ),
          actions: [if (action != null) action],
        ),
      );
    }

    final needsAttention = unconfirmed ||
        authBlocked ||
        attentionIds.isNotEmpty ||
        failedCaptures.isNotEmpty ||
        deletedStrategies.isNotEmpty;
    final title = needsAttention
        ? l10n.outboxBannerAttentionTitle
        : connected
            ? l10n.outboxBannerSyncingTitle
            : l10n.outboxBannerOfflineTitle;
    final detail = unconfirmed
        ? l10n.storeHeldNotConfirmedBody
        : authBlocked
            ? l10n.outboxBannerReconnectDetail
            : workCount == 0 && deletedStrategies.isNotEmpty
                ? l10n.outboxBannerDeletedStrategyDetail(deletedChangeCount)
                : needsAttention
                    ? workCount == 0 || sendingStopped
                        ? l10n.outboxBannerAttentionStrategies(
                            strategyIds.length,
                          )
                        : l10n.outboxBannerAttentionDetail(
                            workCount,
                            strategyIds.length,
                          )
                    : connected
                        ? l10n.outboxBannerSendingDetail(
                            workCount,
                            strategyIds.length,
                          )
                        : l10n.outboxBannerOfflineDetail(workCount);
    return _card(
      context,
      needsAttention: needsAttention,
      connected: connected,
      title: title,
      detail: withUnreadable(detail),
      actions: [
        for (final strategyId in attentionIds)
          if (storeRows[strategyId] case final work?)
            ShadButton.secondary(
              size: ShadButtonSize.sm,
              height: 0,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              onPressed: () => _openStrategy(context, ref, strategyId),
              child: Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    OverflowTooltipText(
                      _shownName(l10n, strategyNames[strategyId] ?? work.name),
                      textAlign: TextAlign.start,
                    ),
                    Text(
                      switch (work.ahead) {
                        StoreNeedsUser(:final leading) when !sendingStopped =>
                          heldReasonWords(l10n, leading),
                        _ => l10n.storeSendingStoppedTooltip,
                      },
                      textAlign: TextAlign.start,
                      style: _detailStyle(context),
                    ),
                  ],
                ),
              ),
            )
          else
            ShadButton.secondary(
              size: ShadButtonSize.sm,
              onPressed: () => _openStrategy(context, ref, strategyId),
              child: Flexible(
                child: Text(
                  _attentionLabel(
                    l10n,
                    strategyId,
                    strategyNames[strategyId],
                    oldOutbox.strategies[strategyId]?.reason,
                    failedMediaByStrategy[strategyId] ?? 0,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
        if (retryableCaptures.isNotEmpty)
          ShadButton.secondary(
            size: ShadButtonSize.sm,
            onPressed: () =>
                ref.read(replayCaptureQueueProvider.notifier).retry(
                      retryableCaptures,
                    ),
            child: Flexible(
              child: Text(
                l10n.outboxBannerRetryCaptures(failedCaptures.length),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        if (failedCaptures.isNotEmpty)
          ShadButton.outline(
            size: ShadButtonSize.sm,
            onPressed: () => _discardCaptures(ref, failedCaptures),
            child: Flexible(
              child: Text(
                l10n.outboxBannerDiscardCaptures(failedCaptures.length),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        for (final strategyId in deletedStrategies.keys)
          ShadButton.outline(
            size: ShadButtonSize.sm,
            onPressed: () => _discardDeleted(ref, strategyId),
            child: Flexible(
              child: Text(
                strategyNames[strategyId]?.trim().isNotEmpty == true
                    ? l10n.outboxBannerDiscardChangesTo(
                        strategyNames[strategyId]!.trim(),
                      )
                    : l10n.outboxBannerDiscardDeletedStrategyChanges,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
      ],
    );
  }

  /// A floating status card, not a banner: it sits over the library's
  /// corner like a floating menu and never moves the grid. The parent
  /// positions it.
  Widget _card(
    BuildContext context, {
    IconData? icon,
    required bool needsAttention,
    required bool connected,
    required String title,
    required String detail,
    required List<Widget> actions,
  }) {
    final theme = ShadTheme.of(context);
    return Container(
      key: const ValueKey('cloud-outbox-summary'),
      constraints: BoxConstraints(
        maxWidth: 360,
        maxHeight:
            MediaQuery.sizeOf(context).height * _windowShareLeftToTheLibrary,
      ),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Settings.tacticalVioletTheme.popover,
        border: Border.all(color: Settings.tacticalVioletTheme.border),
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [Settings.floatingMenuShadow],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              icon ??
                  (needsAttention
                      ? LucideIcons.circleAlert
                      : connected
                          ? LucideIcons.cloudUpload
                          : LucideIcons.cloudOff),
              size: 16,
              color: needsAttention
                  ? theme.colorScheme.destructive
                  : theme.colorScheme.mutedForeground,
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    color: theme.colorScheme.foreground,
                  ),
                ),
                const SizedBox(height: 2),
                Text(detail, style: _detailStyle(context)),
                if (actions.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Flexible(child: _ScrollingRows(actions)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  TextStyle _detailStyle(BuildContext context) => TextStyle(
        fontSize: 12,
        height: 1.35,
        color: ShadTheme.of(context).colorScheme.mutedForeground,
      );

  Future<void> _discardCaptures(
    WidgetRef ref,
    List<ReplayCaptureRecord> captures,
  ) async {
    final l10n = ref.read(l10nProvider);
    final mayHaveLanded = await ref
        .read(replayCaptureQueueProvider.notifier)
        .discard([for (final capture in captures) capture.id]);
    if (mayHaveLanded) {
      Settings.showToast(
        message: l10n.outboxBannerCaptureDiscardedToast,
        backgroundColor: Settings.tacticalVioletTheme.primary,
      );
    }
  }

  Future<void> _discardDeleted(WidgetRef ref, String strategyId) async {
    final mediaUploads = ref.read(cloudMediaUploadQueueProvider.notifier);
    await ref
        .read(strategyOpQueueProvider.notifier)
        .discardDeletedStrategy(strategyId);
    await mediaUploads.clearJobsForStrategy(strategyId);
  }

  void _openStrategy(BuildContext context, WidgetRef ref, String strategyId) {
    final callback = onOpenStrategy;
    if (callback != null) {
      callback(strategyId);
      return;
    }
    switch (StrategyView.open(
      Navigator.of(context),
      asked: ref.read(strategyProvider.notifier).askedByTheUserNow(),
      initialStrategyId: strategyId,
      initialStrategySource: StrategySource.cloud,
    )) {
      case Pushed() || Refused():
        break;
    }
  }

  String _shownName(AppLocalizations l10n, String? strategyName) =>
      strategyName?.trim().isNotEmpty == true
          ? strategyName!.trim()
          : l10n.outboxBannerUnnamedStrategy;

  String _attentionLabel(
    AppLocalizations l10n,
    String id,
    String? strategyName,
    String? reason,
    int failedMediaCount,
  ) {
    final label = _shownName(l10n, strategyName);
    if (reason != null && reason.isNotEmpty) {
      return l10n.outboxBannerReviewSync(label);
    }
    if (failedMediaCount > 0) {
      return l10n.outboxBannerImagesFailed(label, failedMediaCount);
    }
    return l10n.outboxBannerReview(label);
  }
}

class _ScrollingRows extends StatefulWidget {
  const _ScrollingRows(this.rows);

  final List<Widget> rows;

  @override
  State<_ScrollingRows> createState() => _ScrollingRowsState();
}

class _ScrollingRowsState extends State<_ScrollingRows> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppScrollbar(
        controller: _scroll,
        child: SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.only(right: 10),
          child: Wrap(spacing: 8, runSpacing: 8, children: widget.rows),
        ),
      );
}
