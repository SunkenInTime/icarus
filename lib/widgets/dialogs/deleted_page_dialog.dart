import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/collab/trashed_pages_provider.dart'
    show storeRestoreOfferProvider;
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/strategy/store_page_structure.dart' show RestoreOffer;
import 'package:icarus/strategy/strategy_page_source.dart'
    show storeOwnedOpenProvider;
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart'
    show strategyStoppedHereProvider;
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/open_seen.dart' show Changed, GaveWay;
import 'package:shadcn_ui/shadcn_ui.dart';

/// Tells the user that the page on screen was deleted (by a teammate,
/// almost always) while it held their unsaved work, and lets them restore
/// the page, which saves that work, or discard the work. The canvas stays on the page until they
/// choose, so the dialog cannot be dismissed any other way.
class DeletedPageDialog extends ConsumerStatefulWidget {
  const DeletedPageDialog({super.key, required this.page});

  final DeletedPage page;

  static Future<void> show(BuildContext context, DeletedPage page) {
    return showShadDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => DeletedPageDialog(page: page),
    );
  }

  @override
  ConsumerState<DeletedPageDialog> createState() => _DeletedPageDialogState();
}

class _DeletedPageDialogState extends ConsumerState<DeletedPageDialog> {
  bool _isRestoring = false;
  bool _isLeaving = false;

  /// The server can no longer restore the page; discarding is all that is
  /// left.
  bool _isGone = false;
  String? _error;

  void _followOffer(RestoreOffer? offer) {
    switch (offer) {
      case RestoreOffer.offered || RestoreOffer.gone:
        setState(() {
          _isGone = offer == RestoreOffer.gone;
          _error = null;
        });
      case RestoreOffer.notKnownYet || null:
    }
  }

  bool get _isBusy => _isRestoring || _isLeaving;

  bool get _noticeCleared =>
      ref.read(strategyPageSessionProvider).deletedPage != widget.page;

  Future<void> _restore() async {
    final l10n = context.l10n;
    setState(() {
      _isRestoring = true;
      _error = null;
    });
    final outcome = await ref
        .read(strategyPageSessionProvider.notifier)
        .restoreDeletedPage();
    if (!mounted) return;
    if (outcome is! RestoreQueued && _noticeCleared) {
      Navigator.of(context).pop();
      return;
    }
    switch (outcome) {
      case RestoreQueued():
        Navigator.of(context).pop();
        Settings.showToast(
          message: l10n.deletedPageRestoreQueued,
          backgroundColor: Settings.tacticalVioletTheme.primary,
        );
      case RestoreToldWhy():
        setState(() => _isRestoring = false);
      case RestoreGone():
        setState(() {
          _isRestoring = false;
          _isGone = true;
        });
      case RestoreFailed():
        setState(() {
          _isRestoring = false;
          _error = l10n.deletedPageRestoreFailed;
        });
      case RestoreViewOnly():
        setState(() {
          _isRestoring = false;
          _error = l10n.storePageRestoreViewOnly;
        });
      case RestoreAccessLost():
        setState(() {
          _isRestoring = false;
          _error = l10n.storePageRestoreAccessLost;
        });
    }
  }

  Future<void> _discard() async {
    final l10n = context.l10n;
    setState(() {
      _isLeaving = true;
      _error = null;
    });
    final left =
        await ref.read(strategyPageSessionProvider.notifier).leaveDeletedPage();
    if (!mounted) return;
    if (left || _noticeCleared) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _isLeaving = false;
      _error = l10n.deletedPageLeaveFailed;
    });
  }

  void _leaveStopped() {
    final navigator = Navigator.of(context);
    final strategies = ref.read(strategyProvider.notifier);
    _isLeaving = true;
    final asked = strategies.askedByTheUserNow();
    switch (strategies.closeStrategy(asked: asked)) {
      case GaveWay():
        break;
      case Changed():
        ref
            .read(interactionStateProvider.notifier)
            .update(InteractionState.navigation);
        navigator.popUntil((route) => route.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    final stopped = ref.watch(strategyStoppedHereProvider);
    // Leaving the strategy resets the session; nothing is left to read.
    ref.listen(strategyPageSessionProvider.select((state) => state.deletedPage),
        (_, next) {
      if (next == null && !_isBusy) Navigator.of(context).pop();
    });
    if (ref.watch(storeOwnedOpenProvider)) {
      ref.listen(
        storeRestoreOfferProvider(widget.page.pageId),
        (_, next) => _followOffer(next.valueOrNull),
      );
    }
    final theme = ShadTheme.of(context);
    final name = widget.page.name;
    final l10n = context.l10n;

    return ShadDialog.alert(
      title: Text(l10n.deletedPageTitle),
      description: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            stopped
                ? l10n.storeGuardStoppedHereLeave
                : _isGone
                    ? l10n.deletedPageGone(name)
                    : l10n.deletedPageDescription(name),
          ),
          if (_error != null && !stopped) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(color: theme.colorScheme.destructive),
            ),
          ],
        ],
      ),
      actions: [
        if (stopped)
          ShadButton(
            onPressed: _leaveStopped,
            child: Text(l10n.strategyAccessBackToLibrary),
          )
        else if (_isGone)
          ShadButton(
            onPressed: _isBusy ? null : _discard,
            child: Text(l10n.deletedPageDiscardChanges),
          )
        else ...[
          ShadButton.secondary(
            onPressed: _isBusy ? null : _discard,
            child: Text(l10n.deletedPageDiscardChanges),
          ),
          ShadButton(
            onPressed: _isBusy ? null : _restore,
            child: Text(_isRestoring
                ? l10n.deletedPageRestoring
                : l10n.deletedPageRestore),
          ),
        ],
      ],
    );
  }
}
