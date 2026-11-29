import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/widgets/loading_spinner.dart';
import 'package:icarus/widgets/press_scale.dart';
import 'package:icarus_library/icarus_library.dart'
    show BrowserLacks, StorageFull;
import 'package:shadcn_ui/shadcn_ui.dart';

enum StoreWait { heldInAnotherTab, noRoomInThisBrowser }

typedef StoreCover = ({StoreWait wait, bool retrying});

StoreCover? storeCoverOf(LibraryStoreState state) => switch (state) {
      LibraryStoreHeldElsewhere() => (
          wait: StoreWait.heldInAnotherTab,
          retrying: false,
        ),
      LibraryStoreTooSmall() ||
      LibraryStoreRefused(failure: StorageFull() || BrowserLacks()) =>
        (wait: StoreWait.noRoomInThisBrowser, retrying: false),
      LibraryStoreOpening(retryingAfter: final refused?) => switch (
            storeCoverOf(refused)) {
          (:final wait, retrying: _) => (wait: wait, retrying: true),
          null => null,
        },
      _ => null,
    };

class StoreWaitsGate extends ConsumerWidget {
  const StoreWaitsGate({
    super.key,
    required this.child,
    this.appliesHere = kIsWeb,
  });

  final Widget child;
  final bool appliesHere;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cover =
        appliesHere ? storeCoverOf(ref.watch(libraryStoreProvider)) : null;
    final covered = cover != null;
    return Stack(
      children: [
        ExcludeFocus(
          excluding: covered,
          child: IgnorePointer(
            ignoring: covered,
            child: ExcludeSemantics(excluding: covered, child: child),
          ),
        ),
        if (cover != null)
          Positioned.fill(
            child: ShadButtonWrapper(
              wrap: pressScaleButton,
              child: _StoreWaitFace(cover),
            ),
          ),
      ],
    );
  }
}

class _StoreWaitFace extends ConsumerWidget {
  const _StoreWaitFace(this.cover);

  final StoreCover cover;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ShadTheme.of(context);
    final l10n = context.l10n;
    final (:wait, :retrying) = cover;
    final (title, body) = switch (wait) {
      StoreWait.heldInAnotherTab => (
          l10n.storeHeldInAnotherTabTitle,
          l10n.storeHeldInAnotherTabBody,
        ),
      StoreWait.noRoomInThisBrowser => (
          l10n.storeNoRoomTitle,
          l10n.storeNoRoomBody,
        ),
    };
    return ColoredBox(
      color: theme.colorScheme.background,
      child: Center(
        child: ShadDialog(
          closeIcon: const SizedBox.shrink(),
          title: Text(title),
          description: Text(body),
          actions: [
            switch (wait) {
              StoreWait.heldInAnotherTab => const SizedBox.square(
                  dimension: 16,
                  child: LoadingSpinner(strokeWidth: 2),
                ),
              StoreWait.noRoomInThisBrowser => ShadButton(
                  enabled: !retrying,
                  onPressed: () =>
                      ref.read(libraryStoreProvider.notifier).tryAgain(),
                  child: Text(l10n.storeNoRoomTryAgain),
                ),
            },
          ],
        ),
      ),
    );
  }
}
