import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/store_pictures.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart'
    show storeHeldFromServerProvider;
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/strategy/store_choices.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/strategy_page_source.dart'
    show storeOwnedProvider;
import 'package:icarus_library/icarus_library.dart' show Account, LibraryStore;
import 'package:shadcn_ui/shadcn_ui.dart';

/// Tells the reader when their access to the open cloud strategy changes
/// while they have it open. An owner making them a viewer gets a toast, and
/// the editor's own gates take away what they can no longer do. Losing
/// access altogether gets a dialog whose only way on is [onLeave], back to
/// the library.
class StrategyAccessWatcher extends ConsumerStatefulWidget {
  const StrategyAccessWatcher({
    super.key,
    required this.onLeave,
    required this.child,
  });

  /// Leaves the editor for the library.
  final Future<void> Function() onLeave;
  final Widget child;

  @override
  ConsumerState<StrategyAccessWatcher> createState() =>
      _StrategyAccessWatcherState();
}

/// The open strategy and the reader's role on it, as the server last said.
typedef _OpenRole = ({String strategyId, String? role});

class _StrategyAccessWatcherState extends ConsumerState<StrategyAccessWatcher> {
  bool _showingAccessLost = false;

  void _onRoleChanged(_OpenRole? previous, _OpenRole? next) {
    // Only a change on the strategy that stays open: opening another one
    // with less access is not a demotion.
    if (previous == null ||
        next == null ||
        previous.strategyId != next.strategyId ||
        next.role != 'viewer' ||
        !StrategyCapabilities.fromCloudRole(previous.role).canEditPages) {
      return;
    }
    Settings.showToast(
      message: _storeChangeWaiting()
          ? context.l10n.strategyAccessChangedToViewOnlyChangesWaiting
          : context.l10n.strategyAccessChangedToViewOnly,
      backgroundColor: Settings.tacticalVioletTheme.primary,
    );
  }

  bool _storeChangeWaiting() =>
      switch (ref.read(strategySaveStateProvider).storeOwned) {
        StoreOwnedSave(
          storeAheadOfServer:
              StoreSending(:final ops) || StoreNeedsUser(:final ops)
        ) =>
          ops > 0,
        _ => false,
      };

  ({int counted, bool storeUnread}) _unsentChanges(
    WidgetRef ref,
    String? strategyId,
    String? accountId,
  ) {
    final queue = ref.watch(strategyOpQueueProvider);
    final uploads = ref
        .watch(cloudMediaUploadQueueProvider)
        .jobs
        .where((job) => job.strategyPublicId == strategyId)
        .length;
    final held = strategyId == null || accountId == null
        ? 0
        : switch (ref.watch(storeHeldFromServerProvider(
            (strategyId: strategyId, accountId: accountId),
          ))) {
            AsyncValue(hasValue: true, :final value) => value,
            _ => 0,
          };
    return (
      counted: queue.queuedByEntityKey.length +
          queue.inFlightByEntityKey.length +
          queue.pausedByEntityKey.length +
          queue.attentionByEntityKey.length +
          uploads +
          (held ?? 0),
      storeUnread: held == null,
    );
  }

  /// Asks the server again, as [accountId], whether it still refuses
  /// [strategyId]: the dialog may have been open a while, and the owner may
  /// have given access back meanwhile.
  Future<_Recheck> _recheck(String strategyId, String accountId) async {
    bool sameAccount() =>
        ref.read(strategyOpQueueProvider).accountId == accountId;
    if (!sameAccount()) return _Recheck.unsure;
    try {
      await ref.read(convexStrategyRepositoryProvider).fetchShell(strategyId);
      return _Recheck.openAgain;
    } catch (error) {
      return (isTypedConvexForbiddenError(error) ||
                  isTypedConvexNotFoundError(error)) &&
              sameAccount()
          ? _Recheck.refused
          : _Recheck.unsure;
    }
  }

  Future<_AfterDiscard> _discard(String strategyId, String accountId) async {
    final l10n = context.l10n;
    void tell(String message) => Settings.showToast(
          message: message,
          backgroundColor: Settings.tacticalVioletTheme.destructive,
        );
    switch (await _recheck(strategyId, accountId)) {
      case _Recheck.openAgain:
        tell(l10n.strategyAccessCanOpenAgain);
        return _AfterDiscard.leave;
      case _Recheck.unsure:
        tell(l10n.strategyAccessCouldNotConfirm);
        return _AfterDiscard.leave;
      case _Recheck.refused:
        break;
    }
    final LibraryStore? store;
    switch (ref.read(libraryStoreProvider)) {
      case LibraryStoreReady(store: final ready):
        store = ready;
      case LibraryStoreOff():
        store = null;
      case LibraryStoreOpening() ||
            LibraryStoreClosed() ||
            LibraryStoreHeldElsewhere() ||
            LibraryStoreRefused() ||
            LibraryStoreTooSmall() ||
            LibraryStoreStopped():
        tell(l10n.strategyAccessDiscardNotSaved);
        return _AfterDiscard.stay;
    }
    final given = switch (store) {
      final ready? => await ref.read(storeOwnedProvider.notifier).inTurn(
            () => giveUpHeldWork(ready, Account(accountId), strategyId),
          ),
      null => const NothingHeld(),
    };
    switch (given) {
      case ChoiceSaved() || NothingHeld():
        break;
      case ChoiceNotSaved():
        tell(l10n.strategyAccessDiscardNotSaved);
        return _AfterDiscard.stay;
      case ChoiceInDoubt():
        tell(l10n.strategyAccessDiscardInDoubt);
        return _AfterDiscard.leave;
    }
    final removed = await ref
        .read(strategyOpQueueProvider.notifier)
        .discardUnsendableWork(strategyId, accountId: accountId);
    if (!removed) {
      tell(switch (given) {
        ChoiceSaved() => l10n.strategyAccessDiscardInDoubt,
        _ => l10n.strategyAccessDiscardNotSaved,
      });
      return _AfterDiscard.leave;
    }
    switch (await ref
        .read(cloudMediaUploadQueueProvider.notifier)
        .discardUnreferencedJobs(strategyId, accountId: accountId)) {
      case UploadsDiscarded.allRemoved:
        return _AfterDiscard.leave;
      case UploadsDiscarded.removalFailed:
        tell(l10n.strategyAccessDiscardInDoubt);
        return _AfterDiscard.leave;
      case UploadsDiscarded.someKept:
        break;
    }
    final kept = {
      for (final job in ref.read(cloudMediaUploadQueueProvider).jobs)
        if (job.accountId == accountId && job.strategyPublicId == strategyId)
          job.assetPublicId,
    };
    final inUse = store != null &&
        (await picturesHeld(store, strategyId, kept)).held.containsAll(kept);
    Settings.showToast(
      message: inUse
          ? l10n.strategyAccessDiscardImagesInUse(kept.length)
          : l10n.strategyAccessDiscardImagesKept(kept.length),
      backgroundColor: Settings.tacticalVioletTheme.primary,
    );
    return _AfterDiscard.leave;
  }

  Future<_AfterDiscard> _discardOrTell(
    String strategyId,
    String accountId,
  ) async {
    final l10n = context.l10n;
    try {
      return await _discard(strategyId, accountId);
    } catch (_) {
      Settings.showToast(
        message: l10n.strategyAccessDiscardInDoubt,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
      return _AfterDiscard.leave;
    }
  }

  Future<void> _showAccessLost() async {
    if (_showingAccessLost) return;
    _showingAccessLost = true;
    final open = ref.read(strategyProvider);
    // A strategy refused as it opened never became the open one.
    final lost = ref.read(remoteEditorSnapshotProvider).error;
    final strategyId =
        lost is StrategyAccessLost ? lost.strategyPublicId : open.strategyId;
    final name =
        open.strategyId == strategyId ? open.strategyName?.trim() : null;
    final accountId = ref.read(strategyOpQueueProvider).accountId;
    final l10n = context.l10n;
    try {
      var discarding = false;
      await showShadDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => StatefulBuilder(
          builder: (context, setDialog) => Consumer(
            builder: (context, ref, _) {
              final (:counted, :storeUnread) =
                  _unsentChanges(ref, strategyId, accountId);
              final shown = storeUnread ? 0 : counted;
              final body = Text(
                name == null || name.isEmpty
                    ? l10n.strategyAccessLostBodyUnnamed(shown)
                    : l10n.strategyAccessLostBodyNamed(name, shown),
              );
              return ShadDialog.alert(
                title: Text(l10n.strategyAccessLostTitle),
                description: storeUnread
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          body,
                          Text(l10n.storeHeldUnreadableBody),
                        ],
                      )
                    : body,
                actions: [
                  if (counted > 0 && !storeUnread)
                    ShadButton.destructive(
                      key: const ValueKey('access-lost-discard'),
                      enabled: !discarding,
                      onPressed: () async {
                        setDialog(() => discarding = true);
                        final after = strategyId == null || accountId == null
                            ? _AfterDiscard.leave
                            : await _discardOrTell(strategyId, accountId);
                        if (!context.mounted) return;
                        switch (after) {
                          case _AfterDiscard.leave:
                            Navigator.of(context).pop();
                          case _AfterDiscard.stay:
                            setDialog(() => discarding = false);
                        }
                      },
                      child: Text(l10n.commonDiscard),
                    ),
                  ShadButton(
                    enabled: !discarding,
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(l10n.strategyAccessBackToLibrary),
                  ),
                ],
              );
            },
          ),
        ),
      );
    } finally {
      _showingAccessLost = false;
    }
    if (!mounted) return;
    // Whatever the reader had open over the editor (a lineup dialog, a
    // menu) goes first, so leaving takes the editor itself off the stack.
    final editorRoute = ModalRoute.of(context);
    if (editorRoute != null) {
      Navigator.of(context).popUntil((route) => route == editorRoute);
    }
    await widget.onLeave();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<_OpenRole?>(
      remoteEditorSnapshotProvider.select((snapshot) {
        final header = snapshot.valueOrNull?.header;
        return header == null
            ? null
            : (strategyId: header.publicId, role: header.role);
      }),
      _onRoleChanged,
    );
    ref.listen<bool>(strategyAccessLostProvider, (previous, next) {
      if (next && previous != true) _showAccessLost();
    });
    ref.listen<String?>(lastKnownCloudRoleProvider, (previous, next) {
      bool canEdit(String? role) =>
          StrategyCapabilities.fromCloudRole(role).canEditPages;
      if (canEdit(previous) || !canEdit(next)) return;
      unawaited(ref
          .read(cloudMediaUploadQueueProvider.notifier)
          .retryNow(ignoreBackoff: true));
    });
    return widget.child;
  }
}

enum _AfterDiscard { leave, stay }

/// What a second look at a refused strategy found.
enum _Recheck {
  /// Still refused, for the same account: its unsent work can go.
  refused,

  /// It opens again: the work may still land.
  openAgain,

  /// Offline, or the account changed: nothing is decided.
  unsure,
}
