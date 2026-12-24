import 'dart:async';
import 'dart:collection';
import 'dart:developer';
import 'dart:math' show min;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/cloud_library_copy.dart';
import 'package:icarus/collab/cloud_strategy_copy_box.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_client.dart' show isConvexServerFailure;
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/copied_version.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus/library_store/cloud_sender_provider.dart';
import 'package:icarus/library_store/missing_pages.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/cloud_copy_scope_provider.dart';
import 'package:icarus/providers/collab/cloud_media_cache_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/services/cloud_usage_meter.dart';
import 'package:icarus/services/product_metrics.dart';
import 'package:icarus/strategy/strategy_page_source.dart'
    show storeOwnedProvider;

/// Whether [strategyId] can be opened from the copy on this computer. Read
/// while offline, so the library can mark the strategies that need a
/// connection.
final strategyKeptOfflineProvider =
    Provider.autoDispose.family<bool, String>((ref, strategyId) {
  ref.watch(cloudOfflineProvider);
  final scope = ref.watch(cloudCopyScopeProvider);
  if (scope == null) return false;
  return ref.watch(cloudStrategyCopyStoreProvider).keepsStrategy(
        scope,
        strategyId,
      );
});

/// How long a strategy's copy goes before the background refresh makes sure
/// it is current: asks whether it changed (see [CopiedVersion]), and reads
/// it again if it did.
const strategyCopyMaxAge = Duration(hours: 24);

/// How long a copy goes before it is read again whole, changed or not. This
/// heals what a content version can't see: a server change to what a read
/// returns, or an edit made outside the app.
const strategyCopyFullReadMaxAge = Duration(days: 7);

/// The pause between two background reads, so they stay out of the way of
/// the editor's own.
const _backgroundPause = Duration(milliseconds: 500);

const _timeoutsInARowMeaningOffline = 3;

enum _Keeping {
  doneWithStrategy,
  openedNotFilled,
  timedOutWhileConnected,
  cannotGoOn
}

final strategyCopyRefresherProvider =
    NotifierProvider<StrategyCopyRefresher, void>(StrategyCopyRefresher.new);

/// Fills the copy of cloud strategies kept on this computer, one strategy at
/// a time: the whole of a strategy opened online, and, once the cloud
/// connects, every strategy in My Library and Shared whose copy is missing
/// or older than [strategyCopyMaxAge]. Each one brings its placed and
/// lineup images onto disk too.
class StrategyCopyRefresher extends Notifier<void> {
  final _queue = Queue<String>();
  final _queued = <String>{};
  bool _running = false;
  bool _walking = false;
  int _generation = 0;

  /// A connection came (back) while a walk or a read was still running: walk
  /// again once it ends, however it ends.
  bool _walkWanted = false;
  String? _openedNotRead;
  int _openedReads = 0;
  final _revoked = <String>{};

  @override
  void build() {
    ref.listen<bool>(_cloudReadyProvider, (previous, next) {
      if (!next || previous == true) return;
      _walkWanted = true;
      if (_openedNotRead case final opened?) {
        _isOpen(opened) ? keepOpenedStrategy(opened) : _openedNotRead = null;
      }
      _walkIfWanted();
    }, fireImmediately: true);
    ref.listen<CloudCopyScope?>(cloudCopyScopeProvider, (previous, next) {
      if (previous != next) _reset();
    });
    ref.onDispose(_reset);
  }

  /// Reads all of [strategyId], just opened online, into the copy ahead of
  /// anything else waiting.
  void keepOpenedStrategy(String strategyId) {
    if (!_keepsCopies) return;
    _openedNotRead = strategyId;
    _openedReads++;
    _queue.remove(strategyId);
    _queue.addFirst(strategyId);
    _queued.add(strategyId);
    unawaited(_drain());
  }

  /// Walks My Library and Shared and queues every strategy whose copy is
  /// missing, or old and changed since (see [_changedOf]). A strategy the
  /// walk no longer finds is dropped from the copy, but only after every
  /// list was read.
  Future<void> refreshLibrary() async {
    if (_walking) return;
    final scope = ref.read(cloudCopyScopeProvider);
    final store = ref.read(cloudStrategyCopyStoreProvider);
    if (scope == null || !_keepsCopies) return;
    _walking = true;
    final generation = _generation;
    try {
      final (strategyIds, owned) = await _listStrategies();
      if (generation != _generation) return;
      CloudUsageMeter.instance.copyPass(strategyIds.length);
      if (!_libraryReported) {
        _libraryReported = true;
        ProductMetrics.instance
            .cloudLibrary(owned: owned, total: strategyIds.length);
      }
      final now = DateTime.now();
      final toRead = <String>[];
      final toAsk = <String>[];
      for (final id in strategyIds) {
        if (id == _openedNotRead) continue;
        final read = store.lastFullRefresh(scope, id);
        if (read == null ||
            now.difference(read) > strategyCopyFullReadMaxAge ||
            store.missesLaterFields(scope, id) ||
            !store.keepsStrategy(scope, id)) {
          toRead.add(id);
          continue;
        }
        final found = store.lastFoundCurrent(scope, id);
        final current = found != null && found.isAfter(read) ? found : read;
        if (now.difference(current) > strategyCopyMaxAge) toAsk.add(id);
      }
      toRead.addAll(await _changedOf(scope, toAsk, generation));
      if (generation != _generation) return;
      for (final id in toRead) {
        if (_queued.add(id)) _queue.addLast(id);
      }
      for (final id in store.keptStrategyIds(scope)) {
        if (!strategyIds.contains(id)) {
          await store.deleteStrategy(scope, id);
        }
      }
      unawaited(_drain());
    } catch (error, stackTrace) {
      log('Listing strategies to keep offline failed: $error',
          name: 'strategy_copy', error: error, stackTrace: stackTrace);
    } finally {
      _walking = false;
      _walkIfWanted();
    }
  }

  /// Of the copies [ids], the ones to read again. A copy that says what it
  /// was read as (see [CopiedVersion]) is asked about first: one the server
  /// still holds as it was is noted current without being read, and one
  /// that is gone is dropped. The rest, and every one the server couldn't
  /// say about, are read whole. Stops once [generation] has passed.
  Future<List<String>> _changedOf(
    CloudCopyScope scope,
    List<String> ids,
    int generation,
  ) async {
    final store = ref.read(cloudStrategyCopyStoreProvider);
    final copied = <String, CopiedVersion>{};
    final changed = <String>[];
    for (final id in ids) {
      final version = store.copiedVersion(scope, id);
      if (version != null && store.keepsStrategy(scope, id)) {
        copied[id] = version;
      } else {
        changed.add(id);
      }
    }
    final asked = copied.keys.toList();
    const batch = ConvexStrategyRepository.contentVersionsBatch;
    for (var start = 0; start < asked.length; start += batch) {
      if (generation != _generation || scope.hasEnded) break;
      final some = asked.sublist(start, min(start + batch, asked.length));
      final Map<String, CopiedVersion?> current;
      try {
        current = await ref
            .read(convexStrategyRepositoryProvider)
            .fetchContentVersions(some);
      } catch (error, stackTrace) {
        log('Asking whether offline copies are current failed: $error',
            name: 'strategy_copy', error: error, stackTrace: stackTrace);
        changed.addAll(some);
        continue;
      }
      final checkedAt = DateTime.now();
      for (final id in some) {
        if (!current.containsKey(id)) {
          changed.add(id);
        } else if (current[id] == null) {
          // Deleted, or no longer shared: nothing of it can be opened.
          if (!scope.hasEnded) await store.deleteStrategy(scope, id);
        } else if (current[id] == copied[id]) {
          await store.noteFoundCurrent(scope, id, at: checkedAt);
        } else {
          changed.add(id);
        }
      }
    }
    return changed;
  }

  void _walkIfWanted() {
    if (!_walkWanted || _walking || _running) return;
    _walkWanted = false;
    unawaited(refreshLibrary());
  }

  static bool _libraryReported = false;

  /// Every strategy the signed-in account can open from its library: its
  /// own, those shared with it, and those inside folders shared with it;
  /// and how many are its own.
  Future<(Set<String>, int)> _listStrategies() async {
    final repository = ref.read(convexStrategyRepositoryProvider);
    final inventory = await repository.fetchInventory();
    final shared = await repository.fetchSharedStrategies();
    final sharedFolders = await repository.fetchFolders(scope: 'shared');
    final ids = <String>{
      ...inventory.strategies.keys,
      for (final entry in shared) entry.strategy.id,
    };
    for (final folder in sharedFolders) {
      final strategies = await repository.fetchStrategiesForFolder(
        folder.folder.id,
        scope: 'shared',
      );
      ids.addAll(strategies.map((entry) => entry.strategy.id));
    }
    return (ids, inventory.strategies.length);
  }

  Future<void> _drain() async {
    if (_running) return;
    _running = true;
    final generation = _generation;
    var timeouts = 0;
    try {
      while (_queue.isNotEmpty && generation == _generation) {
        final strategyId = _queue.removeFirst();
        _queued.remove(strategyId);
        final keeping = await _keepStrategy(strategyId);
        timeouts =
            keeping == _Keeping.timedOutWhileConnected ? timeouts + 1 : 0;
        if (keeping == _Keeping.cannotGoOn ||
            timeouts == _timeoutsInARowMeaningOffline) {
          // Offline: the next connection walks the library again.
          final opened = _openedNotRead;
          final openedAgain = _queued.contains(opened);
          _queue.clear();
          _queued.clear();
          if (opened == null || !openedAgain) break;
          _queue.add(opened);
          _queued.add(opened);
        }
        if (keeping == _Keeping.doneWithStrategy) _openedWasRead(strategyId);
        if (_queue.isNotEmpty) await Future<void>.delayed(_backgroundPause);
      }
    } finally {
      _running = false;
      _walkIfWanted();
    }
  }

  /// Reads all of [strategyId] into the copy, with its images (see
  /// [keepFullRead]).
  Future<_Keeping> _keepStrategy(String strategyId) async {
    // Written with the scope this read is asked under, so it lands only if
    // that session is still signed in when the answer arrives.
    final scope = ref.read(cloudCopyScopeProvider);
    if (scope == null || ref.read(cloudOfflineProvider)) {
      return _Keeping.cannotGoOn;
    }
    try {
      final askedAt = DateTime.now();
      _revoked.remove(strategyId);
      final (snapshot, filling) = await _readWhole(strategyId, scope);
      final arrivedAt = DateTime.now();
      CloudUsageMeter.instance.copyFullRead(
        [
          ...snapshot.elementsByPage.values,
          ...snapshot.lineupsByPage.values,
        ].fold(0, (rows, page) => rows + page.length),
      );
      if (_revoked.contains(strategyId)) return _Keeping.doneWithStrategy;
      await keepFullRead(
        snapshot,
        scope: scope,
        askedAt: askedAt,
        arrivedAt: arrivedAt,
        contentWritten: () async {
          if (await filling == StoreFill.ended) _openedWasRead(strategyId);
        },
      );
      return switch (await filling) {
        StoreFill.ended => _Keeping.doneWithStrategy,
        StoreFill.cutOff when ref.read(_cloudReadyProvider) =>
          _Keeping.openedNotFilled,
        StoreFill.cutOff => _Keeping.cannotGoOn,
      };
    } catch (error, stackTrace) {
      log('Keeping strategy $strategyId offline failed: $error',
          name: 'strategy_copy', error: error, stackTrace: stackTrace);
      if (isTypedConvexNotFoundError(error) ||
          isTypedConvexForbiddenError(error)) {
        // Deleted, or no longer shared: nothing of it can be opened.
        await ref
            .read(cloudStrategyCopyStoreProvider)
            .deleteStrategy(scope, strategyId);
        return _Keeping.doneWithStrategy;
      }
      if (isConvexServerFailure(error) || !isConvexReadUnanswered(error)) {
        return _Keeping.doneWithStrategy;
      }
      return error is TimeoutException && ref.read(_cloudReadyProvider)
          ? _Keeping.timedOutWhileConnected
          : _Keeping.cannotGoOn;
    }
  }

  void _openedWasRead(String strategyId) {
    if (_openedNotRead == strategyId && !_queued.contains(strategyId)) {
      _openedNotRead = null;
    }
  }

  void accessRevoked(String strategyId) {
    _revoked.add(strategyId);
    _queue.remove(strategyId);
    _queued.remove(strategyId);
    if (_openedNotRead == strategyId) _openedNotRead = null;
  }

  bool _isOpen(String strategyId) =>
      ref.read(remoteEditorSnapshotProvider.notifier).activeStrategyPublicId ==
      strategyId;

  Future<(RemoteFullStrategySnapshot, Future<StoreFill>)> _readWhole(
    String strategyId,
    CloudCopyScope scope,
  ) async {
    final owned = ref.read(storeOwnedProvider);
    final account = owned?.account;
    final openedRead = _openedReads;
    bool storeOwns() {
      final now = ref.read(storeOwnedProvider);
      return openedRead == _openedReads &&
          !scope.hasEnded &&
          now?.strategyId == strategyId &&
          now?.account == account &&
          _isOpen(strategyId);
    }

    if (owned == null || account?.subject != scope.accountId || !storeOwns()) {
      return (
        await ref
            .read(convexStrategyRepositoryProvider)
            .fetchFullSnapshot(strategyId, forOfflineCopy: true),
        Future.value(StoreFill.ended),
      );
    }
    final (:full, :point) = await readWholeStrategy(
      ref.read(storeRepositoryProvider),
      strategyId,
    ).timeout(ref.read(cloudSenderTimingProvider).giveUpAfter);
    final filling = handMissingPagesToStore(
      full,
      point: point,
      store: owned.store,
      account: account!,
      live: ref.read(storeLiveResultsProvider),
      connection: () => ref.read(cloudSenderProvider)?.inputs.connection,
      generation: () => ref
          .read(storeGenerationProvider)()
          .timeout(ref.read(cloudSenderTimingProvider).lookupGiveUpAfter),
      waitsToBeTaken: (subject) =>
          ref
              .read(cloudSenderProvider)
              ?.liveWaits(strategyId)
              .contains(subject) ??
          false,
      stillWanted: storeOwns,
    ).catchError((Object error, StackTrace stackTrace) {
      log('Filling the store with the pages of $strategyId failed: $error',
          name: 'strategy_copy', error: error, stackTrace: stackTrace);
      return StoreFill.cutOff;
    });
    return (full, filling);
  }

  /// Keeps [snapshot], all of one strategy as the server answered a full
  /// read asked at [askedAt] under [scope] and received at [arrivedAt], in
  /// the copy, and brings its images onto disk. It counts as refreshed (see
  /// [CloudStrategyCopyStore.lastFullRefresh]) only once every image is on
  /// disk too, so one that failed to download is tried again by the next
  /// walk. A read made elsewhere (moving a strategy to the cloud reads it
  /// back whole) is kept the same way, so the walk need not make it again.
  /// Throws when the copy could not be written.
  Future<void> keepFullRead(
    RemoteFullStrategySnapshot snapshot, {
    required CloudCopyScope scope,
    required DateTime askedAt,
    required DateTime arrivedAt,
    Future<void> Function()? contentWritten,
  }) async {
    final answer = snapshot.serverAnswer;
    if (answer == null || !_keepsCopies) return;
    final strategyId = snapshot.header.publicId;
    final store = ref.read(cloudStrategyCopyStoreProvider);
    await store.writeFullSnapshot(
      scope,
      answer,
      askedAt: askedAt,
      arrivedAt: arrivedAt,
    );
    await contentWritten?.call();
    // Image files are only ever added here, never deleted. An image
    // still uploading has nothing to download yet.
    final images = {
      for (final asset in snapshot.assetsById.values)
        if (asset.uploadStatus == 'active' && (asset.url?.isNotEmpty ?? false))
          asset.publicId: asset,
    };
    final imagesOnDisk =
        await ref.read(cloudMediaCacheProvider.notifier).ensureAssetIdsCached(
              strategyId: strategyId,
              strategyPublicId: strategyId,
              assetsById: images,
              assetIds: images.keys,
            );
    if (imagesOnDisk) {
      await store.noteFullRefresh(
        scope,
        strategyId,
        at: DateTime.now(),
        version: copiedVersionOf(answer),
      );
    }
  }

  /// False where nothing is kept (web, or a box that would not open): no
  /// read is made for a copy that can't be written.
  bool get _keepsCopies => ref.read(cloudStrategyCopyStoreProvider)
      is! UnavailableCloudStrategyCopyStore;

  void _reset() {
    _generation += 1;
    _openedNotRead = null;
    _queue.clear();
    _queued.clear();
  }
}

/// Whether the cloud can answer reads for the signed-in account right now:
/// set up, and connected. A dropped socket that comes back makes it true
/// again, which resumes a walk the drop stopped.
final _cloudReadyProvider = Provider<bool>((ref) {
  return ref.watch(isCloudWorkspaceAvailableProvider) &&
      !ref.watch(cloudOfflineProvider) &&
      ref.watch(convexConnectionSnapshotProvider);
});
