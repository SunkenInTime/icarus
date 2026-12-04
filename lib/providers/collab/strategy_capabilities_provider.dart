import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/strategy_capabilities.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/strategy_opening_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/canvas_shows.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/strategy_page_source.dart'
    show storeOwnedOpenProvider, viewOnlyBecauseProvider;

export 'package:icarus/collab/strategy_capabilities.dart';

final currentStrategyCapabilitiesProvider =
    Provider<StrategyCapabilities>((ref) {
  final strategy = ref.watch(
    strategyProvider.select((value) => (value.source, value.strategyId)),
  );
  if (strategy.$1 != StrategySource.cloud) {
    return StrategyCapabilities.fullAccess();
  }
  // The role last read is stale once access is confirmed gone.
  if (ref.watch(strategyAccessLostProvider) ||
      ref.watch(viewOnlyBecauseProvider) != null) {
    return StrategyCapabilities.fromCloudRole(null);
  }
  final header = ref.watch(remoteEditorSnapshotProvider).valueOrNull?.header;
  final role = header?.publicId == strategy.$2 ? header?.role : null;
  final capabilities = StrategyCapabilities.fromCloudRole(role);
  if (!ref.watch(storeOwnedOpenProvider)) return capabilities;
  final notRead = ref.watch(storePageNotReadProvider);
  return capabilities.storeOwned(
    pageLoading: notRead != null,
    oldWorkToMove: notRead?.oldWorkToMove ?? false,
  );
});

EditGate editGateOf(
  ProviderContainer container, {
  required String? strategyId,
  required bool Function(StrategyCapabilities capabilities) allows,
}) {
  final open = container.read(strategyProvider);
  if (open.source != StrategySource.cloud) return const EditAllowed();
  if (container.read(strategyAccessLostProvider)) {
    return const EditRefusedAccessLost();
  }
  final header =
      container.read(remoteEditorSnapshotProvider).valueOrNull?.header;
  final role =
      header != null && header.publicId == strategyId ? header.role : null;
  if (role == null) return const EditRefusedWithoutReason();
  if (!allows(StrategyCapabilities.fromCloudRole(role)) ||
      strategyId == open.strategyId &&
          container.read(viewOnlyBecauseProvider) != null &&
          !allows(StrategyCapabilities.fromCloudRole(null))) {
    return const EditRefusedViewOnly();
  }
  if (strategyId == open.strategyId &&
      !allows(container.read(currentStrategyCapabilitiesProvider))) {
    return const EditRefusedWithoutReason();
  }
  return const EditAllowed();
}

/// Whether the signed-in reader lost their access to the open cloud strategy
/// while they had it open (see [StrategyAccessLost]).
final strategyAccessLostProvider = Provider<bool>((ref) {
  return ref.watch(
    remoteEditorSnapshotProvider.select(
      (snapshot) => snapshot.error is StrategyAccessLost,
    ),
  );
});

/// Asked by every mutator that commits a user's edit to the open strategy's
/// page content: placing, moving, changing or removing what is on a page,
/// lineups included, and undo and redo. Access can drop while an edit is in
/// hand (a drag, an open dialog), and the server refuses whatever a reader
/// who cannot edit sends; such an edit changes nothing here rather than show
/// work that will never land. Loading and merging what the server holds
/// never ask. Local strategies can always be edited.
extension PageEditAccess on Ref {
  // Asked of the container, as a one-off question rather than a dependency:
  // the capabilities follow strategyProvider, which listens to the providers
  // that ask, and Riverpod refuses a ref.read back along that path.
  bool get canEditPages {
    if (container.read(strategyOpeningProvider) != null) {
      container
          .read(canvasShowsProvider.notifier)
          .editDuringOpen(container.read(strategyProvider).strategyId);
    }
    return container.read(currentStrategyCapabilitiesProvider).canEditPages;
  }
}

/// Whether the open strategy is view-only for this reader, by the last role
/// the server reported. The editor leaves out its editing panels then, since
/// none of their controls would respond. Layout reads the last known role so
/// a refresh that briefly fails cannot drop an editor's panels mid-session.
final isViewOnlyStrategyProvider = Provider<bool>((ref) {
  final source = ref.watch(strategyProvider.select((value) => value.source));
  return source == StrategySource.cloud &&
      (ref.watch(lastKnownCloudRoleProvider) == 'viewer' ||
          ref.watch(strategyAccessLostProvider) ||
          ref.watch(viewOnlyBecauseProvider) != null);
});

/// Last non-null cloud role reported for the currently open strategy.
///
/// [remoteEditorSnapshotProvider] transiently loses its value during
/// reloads, refresh errors, and auth incidents, so role-dependent UI (like
/// the "View only" note on the cloud sync button) must not read
/// `valueOrNull` directly or it flickers off mid-session. This provider
/// remembers the last role seen for the open strategy and only resets when a
/// different strategy is opened.
/// It is null before the role has ever been known, and once the reader's
/// access is gone: the role last seen no longer holds.
final lastKnownCloudRoleProvider =
    NotifierProvider<LastKnownCloudRoleNotifier, String?>(
  LastKnownCloudRoleNotifier.new,
);

class LastKnownCloudRoleNotifier extends Notifier<String?> {
  @override
  String? build() {
    // Rebuild (and therefore reset the cached role) whenever a different
    // strategy is opened.
    ref.watch(strategyProvider.select((value) => value.strategyId));

    ref.listen(remoteEditorSnapshotProvider, (previous, next) {
      if (next.error is StrategyAccessLost) {
        state = null;
        return;
      }
      final role = next.valueOrNull?.header.role;
      if (role != null) {
        state = role;
      }
    });

    final snapshot = ref.read(remoteEditorSnapshotProvider);
    if (snapshot.error is StrategyAccessLost) return null;
    return snapshot.valueOrNull?.header.role;
  }
}
