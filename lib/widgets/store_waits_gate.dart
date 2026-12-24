import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/library_store/library_migration_start.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/widgets/loading_spinner.dart';
import 'package:icarus/widgets/press_scale.dart';
import 'package:icarus_library/icarus_library.dart'
    show BrowserLacks, StorageFull;
import 'package:shadcn_ui/shadcn_ui.dart';

enum StoreWait { heldInAnotherTab, noRoomInThisBrowser }

final stoppedFacesOnScreenProvider = StateProvider<int>((ref) => 0);

class StoppedFaceOnScreen extends ConsumerStatefulWidget {
  const StoppedFaceOnScreen({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<StoppedFaceOnScreen> createState() =>
      _StoppedFaceOnScreenState();
}

class _StoppedFaceOnScreenState extends ConsumerState<StoppedFaceOnScreen> {
  late final StateController<int> _onScreen =
      ref.read(stoppedFacesOnScreenProvider.notifier);
  var _counted = false;

  void _count(bool onScreen) {
    if (onScreen == _counted) return;
    _counted = onScreen;
    final change = onScreen ? 1 : -1;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_onScreen.mounted) _onScreen.state += change;
    });
  }

  @override
  Widget build(BuildContext context) {
    _count(ModalRoute.of(context)?.isCurrent ?? true);
    return widget.child;
  }

  @override
  void dispose() {
    _count(false);
    super.dispose();
  }
}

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
    final stopped = !covered &&
        ref.watch(libraryStoreStoppedProvider) != null &&
        ref.watch(stoppedFacesOnScreenProvider) == 0;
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
              child: StoreWaitFace(
                cover,
                onTryAgain: () =>
                    ref.read(libraryStoreProvider.notifier).tryAgain(),
              ),
            ),
          ),
        if (stopped)
          const Positioned(
            left: 16,
            right: 16,
            bottom: 24,
            child: Center(
              child: ShadButtonWrapper(
                wrap: pressScaleButton,
                child: _SavingStoppedBar(),
              ),
            ),
          ),
      ],
    );
  }
}

class _SavingStoppedBar extends ConsumerWidget {
  const _SavingStoppedBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ShadTheme.of(context);
    final l10n = context.l10n;
    final retrying = ref.watch(libraryStoreRetryingProvider);
    return Material(
      type: MaterialType.transparency,
      child: Container(
        key: const ValueKey('store-saving-stopped'),
        constraints: const BoxConstraints(maxWidth: 420),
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
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                LucideIcons.circleAlert,
                size: 16,
                color: theme.colorScheme.destructive,
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.storeSavingStoppedTitle,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: theme.colorScheme.foreground,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    l10n.storeSavingStoppedBody,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: theme.colorScheme.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ShadButton(
                    size: ShadButtonSize.sm,
                    expands: false,
                    enabled: !retrying,
                    leading: retrying
                        ? const SizedBox.square(
                            dimension: 14,
                            child: LoadingSpinner(strokeWidth: 2),
                          )
                        : null,
                    onPressed: ref.read(tryStoreAgainProvider),
                    child: Text(l10n.commonTryAgain),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class StoreWaitFace extends StatelessWidget {
  const StoreWaitFace(this.cover, {super.key, required this.onTryAgain});

  final StoreCover cover;
  final VoidCallback onTryAgain;

  @override
  Widget build(BuildContext context) {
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
                  onPressed: onTryAgain,
                  child: Text(l10n.storeNoRoomTryAgain),
                ),
            },
          ],
        ),
      ),
    );
  }
}
