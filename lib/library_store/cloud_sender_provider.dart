import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/convex_client.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/store_batch.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus/collab/transport/convex_transport.dart';
import 'package:icarus/collab/transport/convex_transport_adapter.dart';
import 'package:icarus/config/drive_build.dart';
import 'package:icarus/library_store/call_governor.dart';
import 'package:icarus/library_store/cloud_sender.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/library_store_switch.dart';
import 'package:icarus/library_store/live_results.dart';
import 'package:icarus/library_store/held_reads.dart';
import 'package:icarus/library_store/sender_store.dart';
import 'package:icarus/library_store/store_sessions.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/strategy_opening_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/strategy_page_source.dart'
    show storeOwnedProvider;
import 'package:icarus_library/icarus_library.dart'
    show Account, LibraryStore, TransportFailure;
import 'package:uuid/uuid.dart';

typedef AuthChanges = ({int changes, bool authenticated, String? subject});

final authChangesProvider = Provider<AuthChanges Function()>(
  (ref) => () => (
        changes: ConvexClient.instance.authChanges,
        authenticated: ConvexClient.instance.isAuthenticated,
        subject: ref.read(authProvider).user?.id,
      ),
);

final cloudSenderTimingProvider = Provider<SenderTiming>(
  (ref) => const SenderTiming(),
);

final cloudSenderClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

final storeReconnectProvider = Provider<Future<void> Function()>(
  (ref) => () => ConvexClient.instance.reconnect(),
);

final convexSignInsProvider = Provider<Stream<bool>>(
  (ref) => ConvexClient.instance.authState,
);

final storeTransportProvider = Provider<StampedConvexTransport>(
  (ref) => StampedPlatformTransport(ConvexClient.instance),
);

final storeRepositoryProvider = Provider<ConvexStrategyRepository>(
  (ref) => ConvexStrategyRepository.stamped(ref.read(storeTransportProvider)),
);

final storeBatchSendProvider = Provider<StoreBatchSend>(
  (ref) => storeBatchSenderOver(ref.read(storeRepositoryProvider)),
);

final storeReadsProvider = Provider<StoreReads>((ref) {
  final reads = storeReadsOver(
    ref.read(storeRepositoryProvider),
    canRead: appCanRead,
  );
  if (!driveBuild) return reads;
  return StoreReads(
    pageList: reads.pageList,
    page: ({
      required strategyPublicId,
      required pagePublicId,
      required account,
    }) async =>
        HeldReads.pageFetchesFail
            ? const StoreReadLost(
                TransportFailure.network,
                'the driver holds page reads',
              )
            : reads.page(
                strategyPublicId: strategyPublicId,
                pagePublicId: pagePublicId,
                account: account,
              ),
  );
});

final storeGenerationProvider =
    Provider<Future<({int client, int connection})> Function()>(
  (ref) => ref.read(storeTransportProvider).generation,
);

final senderEditorShowsProvider = Provider<String?>(
  (ref) => ref.watch(
    strategyProvider.select(
      (state) => state.isOpen && state.source == StrategySource.cloud
          ? state.strategyId
          : null,
    ),
  ),
);

final _senderOpenInEditorProvider = Provider<String?>(
  (ref) => switch (ref.watch(strategyOpeningProvider)) {
    StrategyOpening(:final strategyId, source: StrategySource.cloud) =>
      strategyId,
    _ => ref.watch(senderEditorShowsProvider),
  },
);

final senderEditorProvider = Provider<ProviderListenable<String?>>(
  (ref) => _senderOpenInEditorProvider,
);

final senderSignInWatchProvider = Provider<ProviderListenable<Object?>>(
  (ref) => authProvider,
);

final senderConnectionProvider = Provider<int? Function()>(
  (ref) {
    final queue = ref.read(strategyOpQueueProvider.notifier);
    return () => queue.liveStamp;
  },
);

final cloudSenderProvider = NotifierProvider<CloudSenderNotifier, CloudSender?>(
  CloudSenderNotifier.new,
);

final storeLiveResultsProvider = Provider<LiveResultsToSender>(
  (ref) => LiveResultsToSender(),
);

final class LiveResultsToSender implements LiveResults {
  LiveResults _to = const NoLiveResults();
  final _open = <(String, ReadOf), int>{};

  void attach(CloudSender sender) {
    _to = sender;
    for (final MapEntry(key: (strategyId, subject), value: watches)
        in _open.entries) {
      for (var watch = 0; watch < watches; watch++) {
        sender.liveOpened(strategyId, subject);
      }
    }
  }

  void detach(CloudSender sender) {
    if (identical(_to, sender)) _to = const NoLiveResults();
  }

  @override
  void liveOpened(String strategyId, ReadOf subject) {
    _open.update((strategyId, subject), (watches) => watches + 1,
        ifAbsent: () => 1);
    _to.liveOpened(strategyId, subject);
  }

  @override
  void liveArrived(
    String strategyId,
    ReadOf subject,
    Account account,
    StoreReadOutcome outcome,
  ) {
    void arrive() => _to.liveArrived(strategyId, subject, account, outcome);
    if (driveBuild && HeldReads.keep(arrive, page: false)) return;
    arrive();
  }

  @override
  void livePageArrived(
    String strategyId,
    ReadOfPage subject,
    Account account,
    LivePageAnswer answer,
  ) {
    void arrive() => _to.livePageArrived(strategyId, subject, account, answer);
    if (driveBuild && HeldReads.keep(arrive, page: true)) return;
    arrive();
  }

  @override
  void liveClosed(String strategyId, ReadOf subject) {
    final key = (strategyId, subject);
    if ((_open[key] ?? 0) <= 1) {
      _open.remove(key);
    } else {
      _open[key] = _open[key]! - 1;
    }
    _to.liveClosed(strategyId, subject);
  }
}

class CloudSenderNotifier extends Notifier<CloudSender?> {
  var _signOuts = 0;
  Account? _lastAccount;

  LibraryStoreOpened? opened;

  Object? openingThrew;

  @override
  CloudSender? build() => null;

  Future<void> noteOpening(Future<LibraryStoreOpened> opening) async {
    try {
      opened = await opening;
    } catch (error) {
      openingThrew = error;
    }
  }

  CloudSender begin(LibraryStore store, {required String build}) {
    if (state case final running?) return running;
    final sender = CloudSender(
      store: driveBuild ? WireTimingSenderStore(store) : SenderStore(store),
      send: ref.read(storeBatchSendProvider),
      reads: ref.read(storeReadsProvider),
      generation: ref.read(storeGenerationProvider),
      build: build,
      clientId: const Uuid().v4(),
      inputs: _inputs(),
      timing: ref.read(cloudSenderTimingProvider),
      clock: ref.read(cloudSenderClockProvider),
      editorShows: () => ref.read(ref.read(senderEditorProvider)),
      reconnect: ref.read(storeReconnectProvider),
    );
    state = sender;
    final live = ref.read(storeLiveResultsProvider)..attach(sender);
    final editor = ref.read(senderEditorProvider);
    final adoptsOwnedOnly = switch (ref.read(cloudStoreSwitchProvider)) {
      CloudStoreSend(:final ownsEditor) => ownsEditor,
      CloudStoreOff() => false,
    };
    void adoptOpen() {
      if (adoptsOwnedOnly) {
        if (ref.read(storeOwnedProvider) case final owned?) {
          sender.adopt(owned.strategyId);
        }
        return;
      }
      if (ref.read(editor) case final open?) sender.adopt(open);
    }

    void refresh() {
      sender.inputs = _inputs();
      adoptOpen();
    }

    final signIns = ref.read(convexSignInsProvider).listen((_) => refresh());
    ref.listen(ref.read(senderSignInWatchProvider), (_, __) => refresh());
    ref.listen<bool>(convexConnectionSnapshotProvider, (_, __) => refresh());
    ref.listen<String?>(
      editor,
      (_, open) {
        sender.editorOpened(open);
        adoptOpen();
      },
      fireImmediately: true,
    );
    ref.onDispose(() {
      unawaited(signIns.cancel());
      live.detach(sender);
      sender.dispose();
    });
    sender.start();
    return sender;
  }

  Snapshot _inputs() {
    final auth = ref.read(authChangesProvider)();
    final account = switch (auth) {
      (authenticated: true, subject: final named?, changes: _) =>
        Account(named),
      _ => null,
    };
    if (_lastAccount != null && account == null) _signOuts++;
    _lastAccount = account;
    return (
      account: account,
      connection: ref.read(senderConnectionProvider)(),
      signIns: auth.changes,
      signOuts: _signOuts,
    );
  }
}
