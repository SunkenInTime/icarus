import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/widgets/loading_spinner.dart';
import 'package:icarus_library/icarus_library.dart'
    show BrowserLacks, StorageFull;
import 'package:shadcn_ui/shadcn_ui.dart';

enum StoreWait { heldInAnotherTab, noRoomInThisBrowser }

StoreWait? storeWaitOf(LibraryStoreState state) => switch (state) {
      LibraryStoreHeldElsewhere() => StoreWait.heldInAnotherTab,
      LibraryStoreTooSmall() ||
      LibraryStoreRefused(failure: StorageFull() || BrowserLacks()) =>
        StoreWait.noRoomInThisBrowser,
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
    final wait =
        appliesHere ? storeWaitOf(ref.watch(libraryStoreProvider)) : null;
    return Stack(
      children: [
        child,
        if (wait != null) Positioned.fill(child: _StoreWaitFace(wait)),
      ],
    );
  }
}

class _StoreWaitFace extends ConsumerWidget {
  const _StoreWaitFace(this.wait);

  final StoreWait wait;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ShadTheme.of(context);
    final l10n = context.l10n;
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
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: theme.colorScheme.card,
              border: Border.all(color: theme.colorScheme.border),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.foreground,
                  ),
                ),
                const SizedBox(height: 8),
                Text(body, style: theme.textTheme.muted),
                const SizedBox(height: 16),
                switch (wait) {
                  StoreWait.heldInAnotherTab => const SizedBox.square(
                      dimension: 16,
                      child: LoadingSpinner(strokeWidth: 2),
                    ),
                  StoreWait.noRoomInThisBrowser => ShadButton(
                      onPressed: () =>
                          ref.read(libraryStoreProvider.notifier).tryAgain(),
                      child: Text(l10n.storeNoRoomTryAgain),
                    ),
                },
              ],
            ),
          ),
        ),
      ),
    );
  }
}
