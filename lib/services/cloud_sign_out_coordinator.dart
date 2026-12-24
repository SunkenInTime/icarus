import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart';
import 'package:icarus/providers/collab/remote_library_provider.dart';
import 'package:icarus/providers/collab/replay_capture_queue_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/signing_out_provider.dart';
import 'package:icarus/providers/strategy_opening_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/text_draft_provider.dart';
import 'package:icarus/services/guarded_sign_out.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

typedef CloudSignOutPreparation = Future<void> Function();
typedef CloudEditorClose = Future<void> Function();
typedef RawSignOut = Future<bool> Function();

final cloudSignOutPreparationProvider = Provider<CloudSignOutPreparation>(
  (ref) => () async {
    final strategy = ref.read(strategyProvider);
    if (strategy.source != StrategySource.cloud ||
        strategy.strategyId == null) {
      return;
    }
    ref.read(textDraftProvider.notifier).commitAllDrafts();
    await ref
        .read(strategyProvider.notifier)
        .forceSaveNow(strategy.strategyId!);
    // Reconciliation promotes staged media only after the durable strategy op
    // proves its exact reference. Network processing continues independently.
    await ref
        .read(cloudMediaUploadQueueProvider.notifier)
        .retryNow(ignoreBackoff: true);
  },
);

final cloudEditorCloseProvider = Provider<CloudEditorClose>(
  (ref) => ref.read(strategyProvider.notifier).closeCloudForSignOut,
);

final rawSignOutProvider = Provider<RawSignOut>(
  (ref) => () async {
    await ref.read(authProvider.notifier).signOut();
    return !ref.read(authProvider).isAuthenticated;
  },
);

final cloudSignOutRequestProvider = Provider<GuardedSignOutRequest>(
  (ref) {
    var requestInProgress = false;
    return (context) async {
      if (requestInProgress) return false;
      requestInProgress = true;
      try {
        return await _requestCloudSafeSignOut(context, ref);
      } finally {
        requestInProgress = false;
      }
    };
  },
);

Future<bool> _requestCloudSafeSignOut(
  BuildContext context,
  Ref ref,
) async {
  final accountId = ref.read(authProvider).user?.id;
  if (accountId == null) return false;

  try {
    await ref.read(cloudSignOutPreparationProvider)();
  } catch (_) {
    if (context.mounted) await _showPersistenceBlocked(context);
    return false;
  }

  final strategy = ref.read(strategyProvider);
  final saveState = ref.read(strategySaveStateProvider);
  final opQueue = ref.read(strategyOpQueueProvider);
  final mediaQueue = ref.read(cloudMediaUploadQueueProvider);
  final captureQueue = ref.read(replayCaptureQueueProvider);
  final captures = captureQueue.forAccount(accountId);
  final currentStrategyId =
      strategy.source == StrategySource.cloud ? strategy.strategyId : null;
  final stagedMedia = mediaQueue.jobs
      .where((job) =>
          job.accountId == accountId &&
          currentStrategyId == job.strategyPublicId &&
          !job.referenceDurable)
      .toList(growable: false);
  final hasUnstagedActiveWork = ref.read(textDraftProvider).isNotEmpty ||
      stagedMedia.isNotEmpty ||
      saveState.isSaving ||
      currentStrategyId != null && saveState.leavingLosesEdits ||
      (saveState.isDirty &&
          mediaQueue.jobsForStrategy(currentStrategyId).isEmpty);
  if (!opQueue.savesConfirmed ||
      !mediaQueue.savesConfirmed ||
      captureQueue.stuck.isNotEmpty ||
      hasUnstagedActiveWork) {
    if (context.mounted) await _showPersistenceBlocked(context);
    return false;
  }

  final storeWork = ref.read(storeAccountWorkProvider);
  final strategyIds = <String>{
    ...opQueue.stillMoving.strategies.keys,
    for (final work in storeWork) work.strategyId,
    for (final job in mediaQueue.jobs)
      if (job.accountId == accountId) job.strategyPublicId,
    for (final capture in captures) capture.strategyId,
  };
  final workCount = opQueue.stillMoving.workCount +
      mediaQueue.jobs.where((job) => job.accountId == accountId).length +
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
  if (!context.mounted) return false;
  final navigator = Navigator.of(context);
  final confirmed = await _showSignOutConfirmation(
    context,
    workCount: workCount,
    leavesUnreadable: opQueue.loadIssues.isNotEmpty ||
        mediaQueue.loadIssues.isNotEmpty ||
        captureQueue.unreadable > 0,
    strategyIds: strategyIds,
    currentStrategyId: currentStrategyId,
    currentStrategyName: strategy.strategyName,
    strategyNames: {
      // A replay capture's strategy may not be in the cloud yet.
      for (final capture in captures) capture.strategyId: capture.strategyName,
      for (final work in storeWork) work.strategyId: work.name,
      ...ref.read(cloudStrategyNamesProvider),
    },
  );
  if (!confirmed) return false;

  final signingOut = ref.read(signingOutProvider.notifier)..begin();
  final hadCloudEditor =
      ref.read(strategyProvider).source == StrategySource.cloud ||
          ref.read(strategyOpeningProvider)?.source == StrategySource.cloud;
  final bool signedOut;
  final bool signedInAgain;
  try {
    try {
      await ref.read(cloudEditorCloseProvider)();
    } catch (_) {
      signingOut.end();
      if (navigator.mounted) await _showPersistenceBlocked(navigator.context);
      return false;
    }
    final localStayedOpen = ref.read(strategyProvider).source != null ||
        ref.read(strategyOpeningProvider) != null;
    if (hadCloudEditor && !localStayedOpen && navigator.mounted) {
      navigator.popUntil((route) => route.isFirst);
    }
    signedOut = await ref.read(rawSignOutProvider)();
    signedInAgain = !ref.read(signingOutProvider);
  } finally {
    signingOut.end();
  }
  if (!signedOut && !signedInAgain && navigator.mounted) {
    await _showSignOutFailed(
      navigator.context,
      ref.read(authProvider).errorMessage,
    );
  }
  return signedOut;
}

Future<void> _showPersistenceBlocked(BuildContext context) {
  return showShadDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => ShadDialog.alert(
      title: Text(context.l10n.signOutGuardCantSignOutTitle),
      description: Padding(
        padding: const EdgeInsets.all(8),
        child: Text(context.l10n.signOutGuardUnconfirmedDescription),
      ),
      actions: [
        ShadButton(
          key: const ValueKey('sign-out-persistence-blocked'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.signOutGuardStaySignedIn),
        ),
      ],
    ),
  );
}

Future<bool> _showSignOutConfirmation(
  BuildContext context, {
  required int workCount,
  required bool leavesUnreadable,
  required Set<String> strategyIds,
  required String? currentStrategyId,
  required String? currentStrategyName,
  required Map<String, String> strategyNames,
}) async {
  final l10n = context.l10n;
  final hasPendingWork = workCount > 0;
  final warns = hasPendingWork || leavesUnreadable;
  final strategyLabels = strategyIds
      .map((id) => id == currentStrategyId &&
              currentStrategyName?.trim().isNotEmpty == true
          ? currentStrategyName!.trim()
          : (strategyNames[id]?.trim().isNotEmpty == true
              ? strategyNames[id]!.trim()
              : l10n.signOutGuardUnnamedStrategy))
      .toSet()
      .join(', ');
  final result = await showShadDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => ShadDialog.alert(
      title: Text(
        hasPendingWork
            ? l10n.signOutGuardPendingTitle
            : leavesUnreadable
                ? l10n.outboxBannerUnreadableTitle
                : l10n.signOutGuardConfirmTitle,
      ),
      description: Padding(
        padding: const EdgeInsets.all(8),
        child: Text(
          [
            if (hasPendingWork)
              l10n.signOutGuardPendingDescription(
                workCount,
                strategyIds.length,
                strategyLabels,
              ),
            if (leavesUnreadable) l10n.signOutGuardUnreadableDescription,
            if (!warns) l10n.signOutGuardNoPendingDescription,
          ].join('\n\n'),
        ),
      ),
      actions: [
        ShadButton.secondary(
          key: const ValueKey('sign-out-cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.commonCancel),
        ),
        ShadButton.destructive(
          key: const ValueKey('sign-out-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(
            warns ? l10n.signOutGuardSignOutAnyway : l10n.commonSignOut,
          ),
        ),
      ],
    ),
  );
  return result ?? false;
}

Future<void> _showSignOutFailed(BuildContext context, String? message) {
  return showShadDialog<void>(
    context: context,
    builder: (context) => ShadDialog.alert(
      title: Text(context.l10n.signOutGuardFailedTitle),
      description: Padding(
        padding: const EdgeInsets.all(8),
        child: Text(message ?? context.l10n.signOutGuardFailedFallback),
      ),
      actions: [
        ShadButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.signOutGuardOk),
        ),
      ],
    ),
  );
}
