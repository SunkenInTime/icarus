import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/store_batch.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/library_store/sender_store.dart';
import 'package:icarus/providers/in_app_debug_provider.dart';
import 'package:icarus_library/icarus_library.dart';

import 'sender_world.dart';
import 'server_fixtures.dart'
    show pageId, secondPage, servedAccount, strategyId;

const secret = 'Sentinel smoke on B long 7f3a';

List<DebugLogEntry> storeEntries() => [
      for (final entry in appProviderContainer.read(inAppDebugProvider))
        if (entry.source?.startsWith('libraryStore.') ?? false) entry,
    ];

List<String> storeSources() => [
      for (final entry in storeEntries()) entry.source!,
    ];

void expectNoUserContent() {
  for (final entry in appProviderContainer.read(inAppDebugProvider)) {
    expect(entry.toClipboardText(), isNot(contains(secret)));
  }
}

void expectEachOnce() {
  for (final entry in storeEntries()) {
    expect(entry.repeatCount, 1, reason: entry.message);
  }
}

ClaimedBatch batchWith(int attempt) => ClaimedBatch(
      strategyId: strategyId,
      account: servedAccount,
      attempt: attempt,
      clientId: 'client-1',
      ops: [
        StrategyPatchOp(
          opId: 'rename-$attempt',
          expectedStrategyRevision: 1,
          name: secret,
        ),
        ElementDeleteOp(
          opId: '$secret delete $attempt',
          elementPublicId: 'element-1',
          pagePublicId: pageId,
          expectedElementRevision: 1,
          lastWriterWins: true,
        ),
      ],
      session: 1,
      strategyLife: null,
    );

EventsWritten effects(List<QueueEffect> effects) =>
    EventsWritten(strategyId, const [], effects: effects);

final problemKinds =
    <(String, String, DebugLogLevel, SenderReport Function(int))>[
  (
    'an event the queue declined',
    'libraryStore.eventNotApplied',
    DebugLogLevel.warning,
    (_) => const EventNotApplied(strategyId, OlderResult()),
  ),
  (
    'an event naming an op the queue does not hold',
    'libraryStore.eventNotApplied',
    DebugLogLevel.warning,
    (retry) => EventNotApplied(strategyId, NoSuchOp('$secret $retry')),
  ),
  (
    'an event for an op another client sent',
    'libraryStore.eventNotApplied',
    DebugLogLevel.warning,
    (retry) => EventNotApplied(
          strategyId,
          OtherClient('$secret $retry', '$secret client $retry'),
        ),
  ),
  (
    'an event for an op already held as another',
    'libraryStore.eventNotApplied',
    DebugLogLevel.warning,
    (retry) => EventNotApplied(
          strategyId,
          AlreadyHeld('$secret $retry', '$secret held $retry'),
        ),
  ),
  (
    'an event for an op not in the state it names',
    'libraryStore.eventNotApplied',
    DebugLogLevel.warning,
    (retry) => EventNotApplied(
          strategyId,
          NotInThatState('$secret $retry', '$secret view $retry'),
        ),
  ),
  (
    'an event for a row that changed again',
    'libraryStore.eventNotApplied',
    DebugLogLevel.warning,
    (retry) => EventNotApplied(
          strategyId,
          RowChangedAgain(
            '$secret $retry',
            shown: Version(retry),
            held: Version(retry + 1),
          ),
        ),
  ),
  (
    'a batch the server refused for going out unchecked with no basis',
    'libraryStore.uncheckedWithoutBasis',
    DebugLogLevel.error,
    (retry) => UncheckedWithoutBasis(strategyId, batchWith(retry)),
  ),
  (
    'stored rows that disagree with the queue',
    'libraryStore.storedRowsRefused',
    DebugLogLevel.error,
    (_) => const StoredRowsRefused(
          strategyId,
          StoredRowsDisagree(
            '$secret is held here',
            serial: 1,
            strategyPublicId: strategyId,
          ),
        ),
  ),
  (
    'stored results the load dropped',
    'libraryStore.storedResultsDropped',
    DebugLogLevel.warning,
    (_) => const StoredResultsDroppedReport(
          strategyId,
          StoredResultsDropped(
            strategyPublicId: strategyId,
            group: 'read/header',
            problem: secret,
          ),
        ),
  ),
  (
    'stored trash the load could not read',
    'libraryStore.trashUnreadable',
    DebugLogLevel.warning,
    (_) => const StoredTrashUnreadableReport(
          strategyId,
          StoredTrashUnreadable(
            strategyPublicId: strategyId,
            problem: secret,
          ),
        ),
  ),
  (
    'held rows the sender could not read',
    'libraryStore.heldRowsNotRead',
    DebugLogLevel.warning,
    (_) => const HeldRowsNotRead(strategyId, 'the store threw: $secret'),
  ),
  (
    'a write not made now',
    'libraryStore.trouble',
    DebugLogLevel.warning,
    (_) => const WriteNotMade(
          strategyId,
          NotWrittenNow(secret, failure: DeviceFailure(secret)),
        ),
  ),
  (
    'a write held for the strategy',
    'libraryStore.trouble',
    DebugLogLevel.warning,
    (_) => const WriteNotMade(strategyId, StrategyHeld(secret)),
  ),
  (
    'a result the store would not keep',
    'libraryStore.trouble',
    DebugLogLevel.warning,
    (_) => const WriteNotMade(strategyId, ResultNotStored(secret)),
  ),
  (
    'a write the shut store did not make',
    'libraryStore.trouble',
    DebugLogLevel.warning,
    (_) => const WriteNotMade(
          strategyId,
          StoreShut(
            secret,
            failure: StoreStopped(DeviceFailure(secret)),
          ),
        ),
  ),
  (
    'server trash the queue could not read',
    'libraryStore.trashUnreadable',
    DebugLogLevel.warning,
    (_) => effects([const ReportTrashUnreadable(secret)]),
  ),
  (
    'two results at one order with different contents',
    'libraryStore.sameOrderDiffers',
    DebugLogLevel.error,
    (_) => effects([const ReportSameOrderDiffers('page-1')]),
  ),
  (
    'a replaced refusal that names no life',
    'libraryStore.replacedWithoutLife',
    DebugLogLevel.error,
    (retry) => effects([ReportReplacedWithoutLife(retry)]),
  ),
  (
    'a sign-in the server did not take',
    'libraryStore.unauthenticated',
    DebugLogLevel.warning,
    (_) => effects([const ReportUnauthenticated()]),
  ),
  (
    'an answer for another account',
    'libraryStore.accountMismatch',
    DebugLogLevel.warning,
    (_) => effects([const ReportAccountMismatch()]),
  ),
];

ResultPoint onConnection(World world, int connection) => ResultPoint(
      client: 1,
      connection: connection,
      snapshot: world.server.stamp().snapshot,
      serverTime: world.server.serverNow,
    );

void renameTo(World world, String name) {
  Reading<StrategyContent>? read;
  world.store.readStrategy(strategyId).then((value) => read = value);
  world.async.flushMicrotasks();
  final row = (read! as Found<StrategyContent>).value.strategy;
  world.commit([
    StrategyPatchOp(
      opId: 'rename-secret',
      expectedStrategyRevision: (row.toJson()! as Map)['revision']! as int,
      name: name,
    ),
  ]);
}

Map<String, Map<String, String>> copied(MemoryStorage storage) => {
      for (final MapEntry(:key, :value) in storage.contents.entries)
        key: {...value},
    };

void main() {
  setUpAll(() => appProviderContainer = ProviderContainer());
  setUp(
      () => appProviderContainer.read(inAppDebugProvider.notifier).clearLogs());

  group('each problem the sender reports reaches the debug log', () {
    for (final (name, source, level, made) in problemKinds) {
      test(
          '$name: one entry however often it is retried, with none of the '
          'user\'s content', () {
        inWorld((world) {
          appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
          final store = SenderStore(world.store);
          for (var retry = 1; retry <= 5; retry++) {
            store.report(made(retry));
          }
          expect(storeSources(), [source]);
          expect(storeEntries().single.level, level);
          expect(storeEntries().single.message, contains(strategyId));
          expectEachOnce();
          expectNoUserContent();
        }, addStrategy: false);
      });
    }

    test('a different problem of the same kind is its own entry', () {
      inWorld((world) {
        appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
        SenderStore(world.store)
          ..report(effects([const ReportSameOrderDiffers(null)]))
          ..report(effects([const ReportSameOrderDiffers('page-1')]))
          ..report(effects([const ReportSameOrderDiffers(null)]))
          ..report(const StoredRowsRefused(
            strategyId,
            StoredRowsDisagree('first', serial: 1),
          ))
          ..report(const StoredRowsRefused(
            strategyId,
            StoredRowsDisagree('second', serial: 2),
          ))
          ..report(const EventNotApplied(strategyId, SameResult()))
          ..report(const EventNotApplied(strategyId, OlderResult()));
        expect(storeSources(), [
          'libraryStore.sameOrderDiffers',
          'libraryStore.sameOrderDiffers',
          'libraryStore.storedRowsRefused',
          'libraryStore.storedRowsRefused',
          'libraryStore.eventNotApplied',
          'libraryStore.eventNotApplied',
        ]);
        expect(
          storeEntries().first.message,
          contains('the page list'),
        );
        expect(storeEntries()[1].message, contains('page page-1'));
      }, addStrategy: false);
    });

    test(
        'a declined event names its kind with the versions, page, standing '
        'and attempt it carries, and never an op or client id', () {
      inWorld((world) {
        appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
        SenderStore(world.store)
          ..report(const EventNotApplied(
            strategyId,
            RowChangedAgain(
              secret,
              shown: Version(3),
              held: Version(4, life: 2),
            ),
          ))
          ..report(const EventNotApplied(
            strategyId,
            RowNotReadYet(secret, named: Version(5), held: null),
          ))
          ..report(const EventNotApplied(strategyId, PageBeingRestored('p-1')))
          ..report(const EventNotApplied(strategyId, PageBeingRestored('p-2')))
          ..report(const EventNotApplied(strategyId, PageBeingRestored('p-1')))
          ..report(const EventNotApplied(
            strategyId,
            StandingBlocks(Standing.editAccessLost),
          ))
          ..report(const EventNotApplied(strategyId, NotInAttempt(secret, 7)))
          ..report(
              const EventNotApplied(strategyId, OtherClient(secret, secret)))
          ..report(const EventNotApplied(strategyId, OtherEntity(secret)))
          ..report(const EventNotApplied(strategyId, OtherClient('a', 'b')));
        expect(storeEntries().map((entry) => entry.message), [
          endsWith('RowChangedAgain(shown 3, held 4 of life 2)'),
          endsWith('RowNotReadYet(named 5, held null)'),
          endsWith('PageBeingRestored(page p-1)'),
          endsWith('PageBeingRestored(page p-2)'),
          endsWith('StandingBlocks(editAccessLost)'),
          endsWith('NotInAttempt(attempt 7)'),
          endsWith('OtherClient'),
          endsWith('OtherEntity'),
        ]);
        expectEachOnce();
        expectNoUserContent();
      }, addStrategy: false);
    });

    test(
        'a batch refused for going out unchecked counts its unchecked ops '
        'and names none of them', () {
      inWorld((world) {
        appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
        SenderStore(world.store)
            .report(UncheckedWithoutBasis(strategyId, batchWith(3)));
        expect(
          storeEntries().single.message,
          allOf(contains('Attempt 3'), contains('1 unchecked op(s)')),
        );
        expectNoUserContent();
      }, addStrategy: false);
    });

    test(
        'reports of work going as it should, and a store closed on purpose, '
        'write nothing', () {
      inWorld((world) {
        appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
        SenderStore(world.store)
          ..report(SessionOpenedFor(strategyId, 1, world.stamp))
          ..report(ReadRecorded(strategyId, 'the page list', secret, at: start))
          ..report(BatchSentAs(strategyId, batchWith(1)))
          ..report(effects([
            const SessionOpened(1),
            const AnswerAdmitted(1),
            const HoldSendingForUpgrade(),
            const PageResultDeferred('page-1'),
            const StrategySetAside(1),
            const SetAsideDiscarded(1),
            const OpRemoved('rename-1', Delivered(Delivery.applied)),
          ]))
          ..report(const WriteNotMade(
            strategyId,
            StoreShut('the store is closing', failure: StoreClosed()),
          ));
        expect(storeEntries(), isEmpty);
      }, addStrategy: false);
    });

    test(
        'a sender started again on the same store does not log the store\'s '
        'problems a second time, so a restart replaying them stays quiet', () {
      inWorld((world) {
        appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
        const dropped = StoredResultsDropped(
          strategyPublicId: strategyId,
          group: 'read/header',
          problem: secret,
        );
        for (var sender = 0; sender < 3; sender++) {
          SenderStore(world.store)
            ..report(const StoredResultsDroppedReport(strategyId, dropped))
            ..refused(
              strategyId,
              const StoredRowsDisagree('held', serial: 4),
            );
        }
        expect(storeSources(), [
          'libraryStore.storedResultsDropped',
          'libraryStore.storedRowsRefused',
        ]);
      }, addStrategy: false);
    });
  });

  group('the running sender logs what it meets', () {
    test(
        'a held-rows read the closing store turns away is no problem and '
        'logs nothing', () {
      inWorld((world) {
        world.settle();
        appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
        final store = SenderStore(world.store);
        world.store.close();
        HeldOnPage? held;
        store.heldOnPage(strategyId, pageId).then((value) => held = value);
        world.async.flushMicrotasks();
        expect(held, same(HeldOnPage.nothing));
        expect(store.reports, isEmpty);
        expect(storeSources(), isEmpty);
      });
    });

    test(
        'writes the disk refuses over minutes of retries make one entry that '
        'names the failure and none of the strategy\'s content', () {
      inWorld((world) {
        renameTo(world, secret);
        world.commitMove(1);
        world.lease.refusedAreas.add(strategyId);
        appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
        world.settle(const Duration(minutes: 10));
        expect(world.lease.refusedFor[strategyId], greaterThan(2));
        expect(world.status(), contains('could not be written'));
        expect(storeSources(), ['libraryStore.trouble']);
        expect(
          storeEntries().single.message,
          allOf(contains(strategyId), contains('device failure')),
        );
        expectEachOnce();
        expectNoUserContent();
        world.lease.refusedAreas.clear();
      });
    });

    test(
        'a write whose answer is lost is one error entry and not also a '
        'warning for the same write; the store stopping after it is its own '
        'entry', () {
      inWorld((world) {
        renameTo(world, secret);
        appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
        world.lease.inDoubtNext = 1;
        world.settle(const Duration(minutes: 1));
        expect(
          world.sender.store.reports.whereType<WriteNotMade>(),
          isNotEmpty,
        );
        expect(storeSources(), [
          'libraryStore.lostAnswer',
          'libraryStore.trouble',
        ]);
        final [lost, stopped] = storeEntries();
        expect(lost.level, DebugLogLevel.error);
        expect(
          lost.message,
          allOf(contains(strategyId), contains('may have landed')),
        );
        expect(stopped.message, contains('store stopped after device failure'));
        expectEachOnce();
        expectNoUserContent();
      });
    });

    test(
        'a server that twice refuses the sign-in makes one entry, and the '
        'edit still lands after the next sign-in', () {
      inWorld((world) {
        world.settle();
        appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
        for (var refusal = 0; refusal < 2; refusal++) {
          world.server.answerNext(
            strategyId,
            (call) async => StoreBatchRefusedWhole(
              BatchRefusal.unauthenticated,
              point: onConnection(world, 1),
            ),
          );
        }
        world.commitMove(1);
        world.settle(const Duration(minutes: 1));
        world.authChanges = world.authChanges + 1;
        world.settle(const Duration(minutes: 1));
        world.authChanges = world.authChanges + 1;
        world.settle(const Duration(minutes: 2));
        expect(world.server.calls.length, greaterThanOrEqualTo(3));
        expect(world.queueLength(), 0);
        expect(storeSources(), ['libraryStore.unauthenticated']);
        expectEachOnce();
      });
    });

    test(
        'stored rows that disagree with the queue make one error entry over an '
        'hour of the sender meeting them', () {
      final storage = MemoryStorage();
      final server = FakeServer();
      inWorld(
        (world) {
          world.secondPageOnServer();
          world.sender.adopt(strategyId);
          world.settle();
          world
            ..show(pageId)
            ..show(secondPage().page.publicId);
        },
        storage: storage,
        server: server,
        addStrategy: false,
      );
      final contents = copied(storage);
      final area = strategyArea(strategyId);
      final damaged = contents[area]!.keys.firstWhere(
            (key) => key.contains('/e/'),
          );
      contents[area]![damaged] = '{"broken":"$secret"}';
      inWorld(
        (world) {
          appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
          for (var tries = 0; tries < 3; tries++) {
            for (final page in server.rows[strategyId]!.pages) {
              world.store.readPage(strategyId, page.publicId);
            }
            world.settle(const Duration(minutes: 20));
          }
          expect(storeSources(), contains('libraryStore.storedRowsRefused'));
          expect(
            storeSources().where(
              (source) => source == 'libraryStore.storedRowsRefused',
            ),
            hasLength(1),
          );
          expectEachOnce();
          expectNoUserContent();
        },
        storage: MemoryStorage(contents),
        server: server,
        addStrategy: false,
      );
    });

    test(
        'stored results the load drops make one entry naming the group, and '
        'a sender started again over the same store adds none', () {
      final storage = MemoryStorage();
      final server = FakeServer();
      inWorld(
        (world) {
          world.secondPageOnServer();
          world.sender.adopt(strategyId);
          world.settle();
          world
            ..show(pageId)
            ..show(secondPage().page.publicId);
        },
        storage: storage,
        server: server,
        addStrategy: false,
      );
      final contents = copied(storage);
      contents[strategyArea(strategyId)]!['read/header'] =
          '{"version":99,"title":"$secret"}';
      inWorld(
        (world) {
          appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
          world.settle(const Duration(minutes: 1));
          world.commitMove(1);
          world.settle(const Duration(minutes: 1));
          expect(world.server.applied, 1);
          expect(storeSources(), ['libraryStore.storedResultsDropped']);
          expect(storeEntries().single.message, contains('read/header'));
          final again = SenderStore(world.store)..storeProblemsSoFar();
          expect(again.reports, [isA<StoredResultsDroppedReport>()]);
          expect(storeSources(), ['libraryStore.storedResultsDropped']);
          expectEachOnce();
          expectNoUserContent();
        },
        storage: MemoryStorage(contents),
        server: server,
        addStrategy: false,
      );
    });

    test(
        'stored trash the opening store could not read makes one entry once '
        'the sender starts, and a sender started again over the same store '
        'adds none', () {
      final storage = MemoryStorage();
      final server = FakeServer();
      inWorld(
        (world) {
          world.secondPageOnServer();
          world.sender.adopt(strategyId);
          world.settle();
          world
            ..show(pageId)
            ..show(secondPage().page.publicId);
        },
        storage: storage,
        server: server,
        addStrategy: false,
      );
      final contents = copied(storage);
      final area = strategyArea(strategyId);
      final header = jsonDecode(contents[area]!['read/header']!) as Map;
      contents[area]!['read/header'] = jsonEncode({
        ...header,
        'trash': [
          {'publicId': secret, 'deleted': true},
        ],
      });
      contents['library']!['summary/${digestOf(strategyId)}'] =
          '{"broken":"$secret"}';
      appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
      inWorld(
        (world) {
          expect(world.store.trashUnreadable, [
            isA<StoredTrashUnreadable>().having(
              (unreadable) => unreadable.strategyPublicId,
              'strategyPublicId',
              strategyId,
            ),
          ]);
          expect(storeSources(), ['libraryStore.trashUnreadable']);
          world.settle(const Duration(minutes: 1));
          SenderStore(world.store).storeProblemsSoFar();
          expect(storeSources(), ['libraryStore.trashUnreadable']);
          expectEachOnce();
          expectNoUserContent();
        },
        storage: MemoryStorage(contents),
        server: server,
        addStrategy: false,
      );
    });
  });
}
