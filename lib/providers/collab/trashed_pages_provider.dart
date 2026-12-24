import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart'
    show storeFactOf;
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/strategy/store_page_structure.dart';
import 'package:icarus/strategy/strategy_page_source.dart'
    show storeOwnedOpenProvider, storeOwnedProvider;

/// How long after a failed read the trash is read again.
const trashRecheckDelay = Duration(seconds: 15);

/// The longest the trash waits for a page's 30 days to run out before it is
/// read again. Browsers fire a timer longer than about 24.8 days (2^31 ms)
/// at once, which made the web app read the trash over and over while a
/// fresh deletion sat in it; a farther deadline is waited for a day at a
/// time.
const trashExpiryWaitLimit = Duration(days: 1);

/// Whether the open cloud strategy has pages in its trash, so Recently
/// deleted is worth offering. Read again whenever the strategy's revision
/// moves: deleting and restoring a page both move it, element edits do not.
/// A read that fails (offline, say) counts as none and is tried again after
/// [trashRecheckDelay], so the button comes back once the connection does.
/// It is also read again when the first page's 30 days run out, so the button
/// goes with the last restorable page.
final hasTrashedPagesProvider = FutureProvider.autoDispose<bool>((ref) async {
  if (ref.watch(storeOwnedOpenProvider)) {
    return (await ref.watch(storeOfferedPagesProvider.future)).isNotEmpty;
  }
  final (strategyId, _) = ref.watch(
    remoteEditorSnapshotProvider.select(
      (snapshot) => (
        snapshot.valueOrNull?.header.publicId,
        snapshot.valueOrNull?.header.revision,
      ),
    ),
  );
  if (strategyId == null) return false;
  try {
    final pages = await ref
        .read(convexStrategyRepositoryProvider)
        .listTrashedPages(strategyId);
    if (pages.isEmpty) return false;
    final firstExpiry = pages
        .map((page) => page.restorableUntil)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final untilExpiry = firstExpiry.difference(DateTime.now());
    // A deadline already past here may not be on the server's clock yet:
    // wait the usual delay rather than read again at once, over and over.
    final expire = Timer(
      untilExpiry.isNegative
          ? trashRecheckDelay
          : untilExpiry > trashExpiryWaitLimit
              ? trashExpiryWaitLimit
              : untilExpiry,
      ref.invalidateSelf,
    );
    ref.onDispose(expire.cancel);
    return true;
  } catch (_) {
    final recheck = Timer(trashRecheckDelay, ref.invalidateSelf);
    ref.onDispose(recheck.cancel);
    return false;
  }
});

final storeOfferedPagesProvider =
    FutureProvider.autoDispose<List<OfferedPage>>((ref) async {
  ref.watch(remoteEditorSnapshotProvider);
  final offered =
      await ref.read(storePageStructureProvider).offeredForRestore() ??
          const <OfferedPage>[];
  final firstExpiry = [
    for (final page in offered)
      if (page.restorableUntil case final until?) until,
  ].fold<DateTime?>(
    null,
    (first, until) => first == null || until.isBefore(first) ? until : first,
  );
  if (firstExpiry != null) {
    final untilExpiry = firstExpiry.difference(DateTime.now());
    final expire = Timer(
      untilExpiry.isNegative
          ? trashRecheckDelay
          : untilExpiry > trashExpiryWaitLimit
              ? trashExpiryWaitLimit
              : untilExpiry,
      ref.invalidateSelf,
    );
    ref.onDispose(expire.cancel);
  }
  return offered;
});

final storeRestoreOfferProvider =
    StreamProvider.autoDispose.family<RestoreOffer, String>((ref, pageId) {
  final owned = ref.watch(storeOwnedProvider);
  if (owned == null) return Stream.value(RestoreOffer.notKnownYet);
  final structure = ref.read(storePageStructureProvider);
  return storeFactOf(
    ref,
    owned,
    () => structure.restoreOfferOf(pageId),
    same: (before, now) => before == now,
  ).values;
});
