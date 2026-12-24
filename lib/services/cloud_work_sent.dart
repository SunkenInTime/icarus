import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/app_navigator.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/replay_capture_queue_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus/library_store/cloud_sender_provider.dart';
import 'package:icarus_library/icarus_library.dart'
    show Account, KeptInCloud, LibraryOpen, OwnedBy, SignedInAs;
import 'package:shadcn_ui/shadcn_ui.dart';

/// `ref.read` of a widget, a provider or a container.
typedef ProviderReader = T Function<T>(ProviderListenable<T> provider);

/// How long a copy of cloud work waits for this device's changes to land.
const cloudWorkSendTimeout = Duration(seconds: 20);

/// This device holds cloud work the server does not have yet, so a copy
/// read from the server would leave out changes the user can see.
class CloudWorkNotSent implements Exception {
  const CloudWorkNotSent(this.reason);

  final CloudWorkNotSentReason reason;

  /// Work saved on this device could not be read, so none of it can be
  /// shown to have landed.
  bool get unreadable => reason == CloudWorkNotSentReason.unreadable;

  @override
  String toString() => 'CloudWorkNotSent(${reason.name})';
}

final class CloudCopyDeclined implements Exception {
  const CloudCopyDeclined();
}

enum CloudWorkNotSentReason {
  unreadable,
  needsReview,
  uploadFailed,
  stillSending,
  accountChanged,
}

sealed class StrategyWorkSent {
  const StrategyWorkSent();
}

final class StrategyWorkOnServer extends StrategyWorkSent {
  const StrategyWorkOnServer();
}

final class StrategyWorkNotOnServer extends StrategyWorkSent {
  const StrategyWorkNotOnServer(this.reason);

  final CloudWorkNotSentReason reason;
}

Future<StrategyWorkSent> sendStrategyWork(
  ProviderReader read, {
  required String strategyId,
}) async {
  try {
    await sendCloudWork(read, strategyId: strategyId, copy: null);
    return const StrategyWorkOnServer();
  } on CloudWorkNotSent catch (error) {
    return StrategyWorkNotOnServer(error.reason);
  }
}

/// A copy of one cloud strategy that [sendCloudWork] can refuse.
enum CloudStrategyCopy { export, duplicate }

final copyWithoutUnreadableWorkProvider =
    Provider<Future<bool> Function(CloudStrategyCopy)>(
  (ref) => (copy) async {
    final context = appNavigatorKey.currentContext;
    if (context == null || !context.mounted) return false;
    final l10n = ref.read(l10nProvider);
    final goAhead = await showShadDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => ShadDialog.alert(
        title: Text(l10n.outboxBannerUnreadableTitle),
        description: Padding(
          padding: const EdgeInsets.all(8),
          child: Text(l10n.cloudCopyWithoutUnreadable(copy.name)),
        ),
        actions: [
          ShadButton.secondary(
            key: const ValueKey('copy-without-unreadable-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.commonCancel),
          ),
          ShadButton(
            key: const ValueKey('copy-without-unreadable-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.cloudCopyAnyway(copy.name)),
          ),
        ],
      ),
    );
    return goAhead ?? false;
  },
);

String cloudStrategyCopyRefusal(
  AppLocalizations l10n,
  CloudWorkNotSent error,
  CloudStrategyCopy copy,
) =>
    switch ((copy, error.unreadable)) {
      (CloudStrategyCopy.export, true) =>
        l10n.cloudActionExportRefusedUnreadable,
      (CloudStrategyCopy.export, false) =>
        l10n.cloudActionExportRefusedNotSynced,
      (CloudStrategyCopy.duplicate, true) =>
        l10n.cloudActionDuplicateRefusedUnreadable,
      (CloudStrategyCopy.duplicate, false) =>
        l10n.cloudActionDuplicateRefusedNotSynced,
    };

/// Checks, right before a copy is read or made, that the account whose work
/// [sendCloudWork] waited on is still the one signed in. Throws
/// [CloudWorkNotSent] when it is not.
typedef SameAccountCheck = void Function();

/// Sends the open page's edits, then waits until this device has nothing
/// left to send to the cloud for [strategyId], or for any strategy of the
/// signed-in account when it is null. Only then does the server hold
/// everything the user did, so every copy read from the server (an .ica, a
/// backup, a video, a duplicate) waits on this first.
///
/// Both halves must be shown, not assumed:
/// - the canvas of the open strategy was handed to the op queue (see
///   [StrategyPageSource.flushCurrentPage]); while it can't be, it is tried
///   again on every check;
/// - nothing is left in the queues: no edit queued, in flight, held for
///   review or kept for a strategy deleted elsewhere, and no image to
///   upload.
///
/// The queues show the signed-in account's work only, so the wait belongs
/// to the account that started it: once another one signs in, its empty
/// queues would prove nothing. Call the returned check again right before
/// the copy is read or made.
///
/// Throws [CloudWorkNotSent] at once when the work cannot land by waiting
/// (held for review, failed, unreadable, or the account changed), and when
/// it has not landed within [cloudWorkSendTimeout]. [checkpoint] runs before
/// every check, so a caller can stop the wait by throwing from it.
Future<SameAccountCheck> sendCloudWork(
  ProviderReader read, {
  String? strategyId,
  CloudStrategyCopy? copy = CloudStrategyCopy.export,
  bool withoutUnreadable = false,
  void Function()? checkpoint,
}) async {
  bool covers(String id) => strategyId == null || id == strategyId;

  final accountId = read(authProvider).user?.id;
  void sameAccount() {
    if (read(authProvider).user?.id != accountId) {
      throw const CloudWorkNotSent(CloudWorkNotSentReason.accountChanged);
    }
  }

  final open = read(strategyProvider);
  final editorCovered = open.source == StrategySource.cloud &&
      open.strategyId != null &&
      covers(open.strategyId!);
  var canvasQueued = !editorCovered;

  void nothingAheadElsewhere() {
    final ownedOpen = read(storeOwnedProvider)?.strategyId;
    final inStoreElsewhere = [
      if ((accountId, read(cloudSenderProvider)?.store.store.library)
          case (final String account, LibraryOpen(:final list)))
        for (final summary in list.strategies)
          if (summary.sync
              case KeptInCloud(owner: OwnedBy(account: final owner))
              when owner.subject == account &&
                  summary.publicId != ownedOpen &&
                  covers(summary.publicId))
            storeAheadOfServerOf(summary.sync, SignedInAs(Account(account))),
    ];
    if (inStoreElsewhere.any((ahead) => ahead is StoreNeedsUser)) {
      throw const CloudWorkNotSent(CloudWorkNotSentReason.needsReview);
    }
    if (inStoreElsewhere.any((ahead) => ahead is StoreSending)) {
      throw const CloudWorkNotSent(CloudWorkNotSentReason.stillSending);
    }
  }

  nothingAheadElsewhere();

  const step = Duration(milliseconds: 100);
  var waited = Duration.zero;
  // Read from the queues at each check: a save with nothing to send
  // changes no queue state, so nothing listening would hear it finish.
  while (true) {
    checkpoint?.call();
    sameAccount();
    if (!canvasQueued) {
      // Queues the open page's edits, text still being typed included. Not
      // forceSaveNow: when there is nothing to send, it leaves the save
      // chip saying syncing.
      final handover =
          await read(strategyPageSessionProvider.notifier).flushCurrentPage();
      canvasQueued = switch (handover) {
        HeldOnCanvas() || NothingShown() => false,
        QueuedForServer() || NothingToHandOver() => true,
      };
    }
    final ops = read(strategyOpQueueProvider);
    final media = read(cloudMediaUploadQueueProvider);
    final replayPages = read(replayCaptureQueueProvider);
    final anyUnreadable = ops.loadIssues.isNotEmpty ||
        media.loadIssues.isNotEmpty ||
        replayPages.unreadable > 0;
    if (!ops.savesConfirmed ||
        !media.savesConfirmed ||
        anyUnreadable && copy == null) {
      throw const CloudWorkNotSent(CloudWorkNotSentReason.unreadable);
    }
    if (anyUnreadable && !withoutUnreadable) {
      if (!await read(copyWithoutUnreadableWorkProvider)(copy!)) {
        throw const CloudCopyDeclined();
      }
      sameAccount();
      return sendCloudWork(
        read,
        strategyId: strategyId,
        copy: copy,
        withoutUnreadable: true,
        checkpoint: checkpoint,
      );
    }
    final unsent = [
      for (final strategy in ops.stillMoving.strategies.values)
        if (covers(strategy.strategyPublicId) && strategy.workCount > 0)
          strategy,
    ];
    // Kept for a strategy the server no longer has; the user discards it.
    final orphaned = ops.stillMoving.deletedStrategies.keys.any(covers);
    // The upload queue holds the signed-in account's images only.
    final uploads = [
      for (final job in media.jobs)
        if (covers(job.strategyPublicId)) job,
    ];
    final replayPagesAhead = [
      for (final capture in replayPages.forAccount(accountId))
        if (covers(capture.strategyId)) capture,
    ];
    final inStore = switch (read(storeOwnedProvider)) {
      final owned? when covers(owned.strategyId) => storeAheadOfServerIn(
          owned.store,
          owned.strategyId,
          SignedInAs(owned.reader),
        ),
      _ => const StoreMatchesServer(),
    };
    if (canvasQueued &&
        inStore is StoreMatchesServer &&
        unsent.isEmpty &&
        !orphaned &&
        replayPagesAhead.isEmpty &&
        uploads.isEmpty) {
      nothingAheadElsewhere();
      // The flush above was awaited: the account may have changed since.
      sameAccount();
      return sameAccount;
    }
    final needsReview = unsent.any((strategy) => strategy.needsAttention) ||
        orphaned ||
        replayPagesAhead.any(replayPages.needsUser) ||
        inStore is StoreNeedsUser;
    if (needsReview) {
      throw const CloudWorkNotSent(CloudWorkNotSentReason.needsReview);
    }
    if (uploads.any((job) => job.isFailed)) {
      throw const CloudWorkNotSent(CloudWorkNotSentReason.uploadFailed);
    }
    if (waited >= cloudWorkSendTimeout) {
      throw const CloudWorkNotSent(CloudWorkNotSentReason.stillSending);
    }
    await Future<void>.delayed(step);
    waited += step;
  }
}
