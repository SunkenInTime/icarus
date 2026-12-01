@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/library_store/call_governor.dart'
    show ReadMemoryChanges, ReadOfPage;
import 'package:icarus/library_store/cloud_sender.dart';
import 'package:icarus/library_store/cloud_sender_provider.dart';
import 'package:icarus/library_store/library_migration_start.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/library_store_switch.dart';
import 'package:icarus/library_store/sender_store.dart';
import 'package:icarus/library_store/stall_exits.dart';
import 'package:icarus/library_store/store_startup.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/in_app_debug_provider.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/strategy_migrator.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus_library/icarus_library.dart';

import '../library_rows/generated_strategies.dart';
import 'sender_world.dart' show FakeServer, ReadCall, World;
import 'server_fixtures.dart' show serverRows, servedAccount, strategyId;
import 'unit_harness.dart';

StrategyData _strategy(String id) => StrategyMigrator.migrateToCurrentVersion(
      generatedStrategy(Optionals.unset)
          .copyWith(id: id, name: 'Strategy ${id.toUpperCase()}'),
    );

Future<void> _until(String what, bool Function() done) async {
  for (var waited = 0; !done(); waited++) {
    if (waited == 5000) fail('waited too long for $what');
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

Future<void> _untilRead(String what, Future<bool> Function() done) async {
  for (var waited = 0; !await done(); waited++) {
    if (waited == 5000) fail('waited too long for $what');
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

final class _Faults {
  var left = 0;
}

final class _FaultingSenderStore extends SenderStore {
  _FaultingSenderStore(super.store, this.faults) : super(keepsAllReports: true);

  final _Faults faults;

  @override
  List<StoredStrategy> strategies() {
    if (faults.left > 0) {
      faults.left--;
      throw StateError('a step went wrong');
    }
    return super.strategies();
  }
}

final class _SignedOut extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState.fromSession(null);
}

List<String> _threwReports() => [
      for (final entry in appProviderContainer.read(inAppDebugProvider))
        if (entry.source == 'cloud_sender:threw') entry.message,
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => appProviderContainer = ProviderContainer());
  late Directory directory;
  late ProviderContainer container;
  late FakeServer server;
  late _Faults faults;

  setUp(() async {
    directory = await openUnitHive();
    await Hive.box<StrategyData>(HiveBoxNames.strategiesBox)
        .put('a', _strategy('a'));
    final made = faults = _Faults();
    server = FakeServer()
      ..owners[strategyId] = servedAccount
      ..rows[strategyId] = serverRows()
      ..connection = 1
      ..clock = DateTime.now;
    appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_SignedOut.new),
        storeBatchSendProvider.overrideWithValue(server.send),
        convexSignInsProvider.overrideWithValue(const Stream.empty()),
        storeReadsProvider.overrideWithValue(server.reads),
        storeGenerationProvider.overrideWithValue(server.generation),
        senderEditorProvider
            .overrideWithValue(Provider<String?>((ref) => null)),
        senderSignInWatchProvider
            .overrideWithValue(Provider<Object?>((ref) => null)),
        senderConnectionProvider.overrideWithValue(() => 1),
        convexConnectionSnapshotProvider.overrideWith((ref) => true),
        authChangesProvider.overrideWithValue(
          () => (changes: 1, authenticated: true, subject: 'account-a'),
        ),
        cloudSenderTimingProvider.overrideWithValue(
          const SenderTiming(firstLiveResult: Duration(milliseconds: 300)),
        ),
        senderStoreProvider.overrideWithValue(
          (store) => _FaultingSenderStore(store, made),
        ),
      ],
    );
  });
  tearDown(() async {
    await container.read(libraryStoreProvider.notifier).close();
    container.dispose();
    LocalLibrary.source = const LibraryInHive();
    await closeUnitHive();
  });

  LibraryStore store() => switch (container.read(libraryStoreProvider)) {
        LibraryStoreReady(:final store) => store,
        final other => fail('$other'),
      };

  CloudSender sender() => container.read(cloudSenderProvider)!;

  Future<void> open() async {
    final opening = await openLibraryOnStore(
      container,
      LibraryStoreLaunch.parse(
        const [LibraryStoreLaunch.storeFlag, LibraryStoreLaunch.cloudSendFlag],
        mayShadow: true,
      ),
      hiveDirectory: directory.path,
      allowsLocalLibrary: true,
      build: 'b',
      bringUpToDate: () async {},
      servedAgain: () {},
      firstFrame: Future.value(),
    );
    beginCloudSender(
      container,
      (opening: opening, cloudSends: true),
      build: 'b',
    );
    await _until(
      'the sender',
      () => container.read(cloudSenderProvider) != null,
    );
  }

  Future<void> adopted() async {
    final first = sender();
    first.adopt(strategyId);
    await _until('the adoption', () => !first.adopting(strategyId));
    final page = serverRows().pages.first.publicId;
    first
      ..liveOpened(strategyId, ReadOfPage(page))
      ..liveArrived(
        strategyId,
        ReadOfPage(page),
        servedAccount,
        server.answerNow(ReadCall(strategyId, page, servedAccount)),
      );
    await _untilRead(
      'the page shown',
      () async => switch (await store().readPage(strategyId, page)) {
        Found(:final value) => value.elements.isNotEmpty,
        _ => false,
      },
    );
    first.liveClosed(strategyId, ReadOfPage(page));
  }

  Future<void> commitMove(String opId, {int to = 1}) async {
    final element = switch (await store().readPage(
      strategyId,
      serverRows().pages.first.publicId,
    )) {
      Found(:final value) => value.elements.whereType<LiveElement>().first,
      final other => fail('$other'),
    };
    final seen = switch (await store().readStrategy(strategyId)) {
      Found(:final value) => value,
      final other => fail('$other'),
    };
    expect(
      await store().commitAllAs(
        servedAccount,
        strategyId,
        [World.moveOf(element, to, opId)],
        seen: seen,
      ),
      isA<Saved<Object?, Object?>>(),
    );
  }

  Future<CloudStrategy> queue() async =>
      switch (await store().readStrategy(strategyId)) {
        Found(value: StrategyContent(sync: final CloudStrategy cloud)) => cloud,
        final other => fail('$other'),
      };

  test(
      'a step that throws with a batch out ends that sender, not busy, its '
      'error reported with its stack; a new sender writes that the app '
      'restarted, which fails the attempt as closed while sending, sends the '
      'ops again, and they land once', () async {
    await open();
    await adopted();
    final first = sender();
    final oldAnswer = Completer<void>();
    final newAnswer = Completer<void>();
    for (final answer in [oldAnswer, newAnswer]) {
      server.answerNext(strategyId, (call) {
        final outcome = server.applyAll(call);
        return answer.future.then((_) => outcome);
      });
    }
    await commitMove('move-1');
    await _until('the batch sent', () => server.log.contains('send move-1'));

    faults.left = 1;
    first.wake();
    await _until('the first sender to end', () => first.ended != null);

    expect(first.ended, contains('a step threw'));
    expect(first.threw?.error, isA<StateError>());
    expect(first.threw?.stack, isNotNull);
    expect(first.busy, isFalse);
    expect(_threwReports(), [contains('a new one starts')]);
    expect(
      appProviderContainer
          .read(inAppDebugProvider)
          .where((entry) => entry.source == 'cloud_sender:threw')
          .single
          .stackTrace,
      isNotNull,
    );
    await _until('a new sender', () => !identical(sender(), first));
    expect(container.read(senderRunProvider), isA<SenderRestarted>());

    await _until(
      'the ops sent again',
      () => server.log.where((line) => line == 'send move-1').length == 2,
    );
    final restarted = sender();
    expect(
      [
        for (final report in restarted.store.reports)
          if (report case EventsWritten(:final events))
            for (final event in events)
              if (event is AppRestarted) event,
      ],
      isNotEmpty,
    );
    final failed = (await queue()).queue.attempts.values.where(
          (attempt) => switch (attempt.outcome) {
            AttemptFailed(cause: AppClosedWhileSending()) => true,
            _ => false,
          },
        );
    expect(failed, hasLength(1));
    expect(
      (await queue()).queue.attempts.values.where(
            (attempt) => attempt.outcome is AttemptOpen,
          ),
      hasLength(1),
    );

    oldAnswer.complete();
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(
      [for (final entry in (await queue()).queue.entries) entry.id],
      contains('move-1'),
    );
    newAnswer.complete();
    await _untilRead(
      'the queue empty',
      () async => (await queue()).queue.entries.isEmpty,
    );
    expect(server.appliedTimes[(strategyId, 'move-1')], 1);
    expect(restarted.ended, isNull);
  });

  test(
      'a new sender that throws straight away stops sending: nothing more is '
      'sent, nothing leaves the queue, and the run says stopped', () async {
    await open();
    await adopted();
    final first = sender();
    faults.left = 2;
    await commitMove('move-2');
    await _until('the first sender to end', () => first.ended != null);
    await _until(
      'sending stopped',
      () => container.read(senderRunProvider) is SenderStopped,
    );
    final second = sender();
    expect(identical(second, first), isFalse);
    expect(second.ended, contains('a step threw'));
    expect(second.busy, isFalse);
    expect(_threwReports(), [
      contains('a new one starts'),
      contains('sending stopped until Icarus restarts'),
    ]);

    final sends = server.log.length;
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(server.log, hasLength(sends));
    expect(server.log, isNot(contains('send move-2')));
    expect(
      [for (final entry in (await queue()).queue.entries) entry.id],
      contains('move-2'),
    );
    expect(identical(sender(), second), isTrue);
  });

  test(
      'a second throw stops sending even after the restarted sender has run '
      'clean for many passes: no third sender, and no read or send after it',
      () async {
    await open();
    await adopted();
    final begun = <CloudSender>[];
    container.listen<CloudSender?>(cloudSenderProvider, (_, next) {
      if (next != null && !begun.contains(next)) begun.add(next);
    }, fireImmediately: true);
    final first = sender();
    faults.left = 1;
    first.wake();
    await _until('a new sender', () => !identical(sender(), first));
    final second = sender();
    await commitMove('move-6', to: 6);
    await _until('move-6 sent', () => server.log.contains('send move-6'));
    while (second.looks < 12) {
      second.wake();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(container.read(senderRunProvider), isA<SenderRestarted>());

    faults.left = 1;
    second.wake();
    await _until('the second sender to end', () => second.ended != null);
    expect(container.read(senderRunProvider), isA<SenderStopped>());
    expect(_threwReports(), [
      contains('a new one starts'),
      contains('a second time in this run'),
    ]);
    final reads = server.readCalls.length;
    final sends = server.log.length;
    await commitMove('move-7', to: 7);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(identical(sender(), second), isTrue);
    expect(begun, hasLength(2));
    expect(server.readCalls, hasLength(reads));
    expect(server.log, hasLength(sends));
    expect(
      [for (final entry in (await queue()).queue.entries) entry.id],
      contains('move-7'),
    );
  });

  test(
      'a new sender after a throw starts with fresh read memory: a read the '
      'old one had stopped after forbidden refusals is not stopped for it',
      () async {
    await open();
    await adopted();
    final first = sender();
    var memory = first.readMemory(strategyId);
    for (var refusal = 0; refusal < 6; refusal++) {
      memory = memory.climbed('page p1', DateTime.now(), StallExit.forbidden);
    }
    first.rememberReads(strategyId, memory);
    expect(first.readMemory(strategyId).settle['page p1']?.forbidden, 6);

    faults.left = 1;
    first.wake();
    await _until('a new sender', () => !identical(sender(), first));
    expect(sender().readMemory(strategyId).settle, isEmpty);
  });

  group('with every page of the strategy watched', () {
    final watches = [
      for (final page in serverRows().pages) ReadOfPage(page.publicId),
    ];

    Future<void> watched() async {
      await open();
      await adopted();
      final live = container.read(storeLiveResultsProvider);
      for (final watch in watches) {
        live
          ..liveOpened(strategyId, watch)
          ..liveArrived(
            strategyId,
            watch,
            servedAccount,
            server.answerNow(ReadCall(strategyId, watch.page, servedAccount)),
          );
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }

    Future<CloudSender> restarted() async {
      final first = sender();
      faults.left = 1;
      first.wake();
      await _until('a new sender', () => !identical(sender(), first));
      return sender();
    }

    test(
        'a restart costs one fresh read per open watch, counted from just '
        'before the throw with no live result arriving, and none once the '
        'watches answer again', () async {
      await watched();
      final before = server.readCalls.length;
      await restarted();
      await Future<void>.delayed(const Duration(seconds: 2));
      final read = server.readCalls.skip(before).toList();
      expect(
        [for (final call in read) call.page],
        unorderedEquals([for (final watch in watches) watch.page]),
      );

      final live = container.read(storeLiveResultsProvider);
      for (final watch in watches) {
        live.liveArrived(
          strategyId,
          watch,
          servedAccount,
          server.answerNow(ReadCall(strategyId, watch.page, servedAccount)),
        );
      }
      final answered = server.readCalls.length;
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(server.readCalls.length, answered);
    });

    test(
        'a teammate\'s change that reached the server but not the store '
        'before the throw is in the store after the restart, from its fresh '
        'read, with no live result arriving', () async {
      await watched();
      final page = serverRows().pages.first.publicId;
      final element = switch (await store().readPage(strategyId, page)) {
        Found(:final value) => value.elements.whereType<LiveElement>().first,
        final other => fail('$other'),
      };
      server.teammate(strategyId, World.moveOf(element, 7, 'mate-move'));
      await restarted();
      await _untilRead(
        "the teammate's move in the store",
        () async => switch (await store().readPage(strategyId, page)) {
          Found(:final value) => value.elements.whereType<LiveElement>().any(
              (item) =>
                  item.publicId == element.publicId &&
                  '${item.payload.data.toJson()['position']}' ==
                      '${{'dx': 107.0, 'dy': 57.0}}'),
          _ => false,
        },
      );
    });
  });
}
