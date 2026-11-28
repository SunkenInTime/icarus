import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/generated/convex_error_codes.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus/collab/transport/convex_transport.dart';
import 'package:icarus/library_store/library_store_open.dart' show appCanRead;
import 'package:icarus_library/icarus_library.dart';

import 'strategy_copy_fixtures.dart';

const _stamp = ResultStamp(
  client: 2,
  connection: 3,
  snapshot: 41,
  serverTime: 1795435204780123456,
);

const _point = ResultPoint(
  client: 2,
  connection: 3,
  snapshot: 41,
  serverTime: 1795435204780123456,
);

final class _Reading implements StampedConvexTransport {
  final queries = <(String, Map<String, Object?>)>[];
  Object? Function(String name)? answer;

  @override
  Future<Stamped<ConvexValue>> queryStamped(
    String name,
    ConvexObject args,
  ) async {
    queries.add((name, args.toDart()));
    try {
      return StampedValue(ConvexValue.fromDart(answer!(name)), _stamp);
    } on ConvexFunctionException catch (error) {
      return StampedError(
        ConvexTransportError(rawCode: error.rawCode, message: error.message),
        _stamp,
      );
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

const strategy = 'strategy';
final owner = Account('account-a');

Map<String, Object?> listAnswer({String role = 'owner'}) => {
      'header': {...headerRow(), 'role': role},
      'pages': [
        {
          ...pageRow('p1'),
          'settings': null,
          'contentRevision': 1,
          'contentCreatedAt': 1.0,
          'contentUpdatedAt': 1.0,
        },
      ],
    };

Map<String, Object?> pageAnswer() => {
      'page': pageRow('p1'),
      'content': contentRow(),
      'elements': [agentRow('a1', 'p1', revision: 4)],
      'lineups': <Object?>[],
      'assets': <Object?>[],
    };

ConvexFunctionException refusal(String code) => ConvexFunctionException(
      code: ConvexErrorCode.fromWireName(code),
      rawCode: code,
      message: 'refused',
    );

void main() {
  late _Reading transport;
  late StoreReads reads;

  setUp(() {
    transport = _Reading();
    reads = storeReadsOver(
      ConvexStrategyRepository.stamped(transport),
      canRead: appCanRead,
    );
  });

  test(
      'the page list is read once, naming the account, and comes back as the '
      'store\'s header with the caller\'s role', () async {
    transport.answer = (_) => listAnswer();
    final outcome = await reads.pageList(
      strategyPublicId: strategy,
      account: owner,
    );
    final (name, args) = transport.queries.single;
    expect(name, 'strategy:getPageList');
    expect(args['accountSubject'], 'account-a');
    expect(args['strategyPublicId'], strategy);
    expect(args['clientProtocolVersion'], isNotNull);
    final answered = outcome as StoreReadAnswered;
    expect(answered.point, _point);
    expect(answered.role, StoreReadRole.owner);
    expect(answered.role!.edits, isTrue);
    final header = answered.base as HeaderRead;
    expect([for (final page in header.pages) page.publicId], ['p1']);
    expect(header.role, const RoleKnown(CloudRole.owner));
  });

  Map<String, Object?> trashedEntry({
    required String id,
    required Object deletedBy,
    required int deletedAt,
    required int sortIndex,
    required int revision,
    bool isAutoNamed = false,
    bool isAttack = false,
  }) =>
      {
        'createdAt': 1795828100000 + revision,
        'deletedAt': deletedAt,
        'deletedBy': deletedBy,
        'isAttack': isAttack,
        'isAutoNamed': isAutoNamed,
        'name': 'Page $id',
        'publicId': id,
        'restorableUntil': deletedAt + 2592000000,
        'revision': revision,
        'sortIndex': sortIndex,
        'strategyPublicId': strategy,
      };

  final listedTrash = [
    trashedEntry(
      id: 'p3',
      deletedBy: {'name': 'jules'},
      deletedAt: 1795828112278,
      sortIndex: 2,
      revision: 2,
      isAttack: true,
    ),
    trashedEntry(
      id: 'p2',
      deletedBy: 'you',
      deletedAt: 1795828111096,
      sortIndex: 1,
      revision: 5,
      isAutoNamed: true,
    ),
  ];

  Future<HeaderRead> listed(Map<String, Object?> answer) async {
    transport.answer = (_) => answer;
    final outcome = await reads.pageList(
      strategyPublicId: strategy,
      account: owner,
    );
    return (outcome as StoreReadAnswered).base as HeaderRead;
  }

  DateTime at(int millis) =>
      DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);

  test(
      'the page list asks for the trash and carries each trashed page beside '
      'the live pages, every field as the server sent it, and the store '
      'keeps them as its side list', () async {
    final header = await listed({...listAnswer(), 'trashedPages': listedTrash});
    expect(transport.queries.single.$2['includeTrashed'], isTrue);
    expect([for (final page in header.pages) page.publicId], ['p1']);
    final trash = header.trash as TrashKnown;
    expect(trash.pages, hasLength(2));
    for (final (page, wire) in [
      for (var i = 0; i < 2; i++) (trash.pages[i], listedTrash[i]),
    ]) {
      expect(page.publicId, wire['publicId']);
      expect(page.strategyPublicId, wire['strategyPublicId']);
      expect(page.name, wire['name']);
      expect(page.isAutoNamed, wire['isAutoNamed']);
      expect(page.isAttack, wire['isAttack']);
      expect(page.sortIndex, wire['sortIndex']);
      expect(page.revision, wire['revision']);
      expect(createdAtOf(page), wire['createdAt']);
      expect(page.deletedAt, at(wire['deletedAt']! as int));
      expect(page.restorableUntil, at(wire['restorableUntil']! as int));
    }
    expect([
      for (final page in trash.pages) page.deletedBy
    ], const [
      DeletedByName('jules'),
      DeletedByYou(),
    ]);
    expect(
      Shown.nothing
          .withTrashFrom(
            header.trash,
            const ResultOrder(session: 1, client: 2, snapshot: 41),
          )
          .shown
          .trashListed,
      trash,
    );
  });

  test(
      'a page list read without asking for the trash leaves it not known, '
      'and one that asked and got none makes it known and empty', () async {
    expect((await listed(listAnswer())).trash, const TrashNotKnown());
    expect(
      (await listed({...listAnswer(), 'trashedPages': <Object?>[]})).trash,
      TrashKnown(const []),
    );
  });

  test(
      'a viewer\'s page list takes no trash, even a reply that carries '
      'entries', () async {
    final header = await listed({
      ...listAnswer(role: 'viewer'),
      'trashedPages': listedTrash,
    });
    expect(header.trash, TrashKnown(const []));
  });

  test(
      'a trash entry this build cannot read costs only the trash: the live '
      'pages are read as normal and the trash is unreadable', () async {
    final header = await listed({
      ...listAnswer(),
      'trashedPages': [
        listedTrash.first,
        {...listedTrash.last, 'revision': 1.5},
      ],
    });
    expect([for (final page in header.pages) page.publicId], ['p1']);
    expect(header.trash, isA<TrashUnreadable>());
  });

  test('a viewer\'s page list says the caller cannot edit', () async {
    transport.answer = (_) => listAnswer(role: 'viewer');
    final outcome = await reads.pageList(
      strategyPublicId: strategy,
      account: owner,
    );
    expect((outcome as StoreReadAnswered).role!.edits, isFalse);
    expect(
      (outcome.base as HeaderRead).role,
      const RoleKnown(CloudRole.viewer),
    );
  });

  test('a page carries every picture the server listed for it, as listed',
      () async {
    transport.answer = (_) => {
          ...pageAnswer(),
          'assets': [assetRow('pic-1')],
        };
    final outcome = await reads.page(
      strategyPublicId: strategy,
      pagePublicId: 'p1',
      account: owner,
    );
    final page = (outcome as StoreReadAnswered).base as PageRead;
    expect(page.pictures, {
      'pic-1': const PictureAsset(
        provider: 'r2',
        uploadStatus: 'active',
        fileExtension: '.png',
        mimeType: 'image/png',
        url: 'https://images.example/pic-1.png',
      ),
    });
  });

  test(
      'a page is read once, naming the account, and comes back as the '
      'store\'s page with its rows', () async {
    transport.answer = (_) => pageAnswer();
    final outcome = await reads.page(
      strategyPublicId: strategy,
      pagePublicId: 'p1',
      account: owner,
    );
    final (name, args) = transport.queries.single;
    expect(name, 'page:getSnapshot');
    expect(args['accountSubject'], 'account-a');
    expect(args['pagePublicId'], 'p1');
    expect(args['acceptsPictureIds'], true);
    expect(args['elementFieldLevel'], isNotNull);
    final answered = outcome as StoreReadAnswered;
    expect(answered.role, isNull);
    final page = answered.base as PageRead;
    expect(page.page.publicId, 'p1');
    expect(page.pictures, isEmpty);
    expect(
      [for (final row in page.elements) (row as LiveElement).revision],
      [4],
    );
  });

  test(
      'a row this build cannot read comes back kept whole as unreadable, not '
      'dropped', () async {
    transport.answer = (_) => {
          ...pageAnswer(),
          'elements': [
            {
              ...agentRow('a1', 'p1'),
              'payload': {
                ...(agentRow('a1', 'p1')['payload']! as Map),
                'payloadVersion': 999,
              },
            },
          ],
        };
    final outcome = await reads.page(
      strategyPublicId: strategy,
      pagePublicId: 'p1',
      account: owner,
    );
    final page = (outcome as StoreReadAnswered).base as PageRead;
    expect(page.elements.single, isA<UnreadableElement>());
  });

  test('each refusal of a read has one meaning to the store', () async {
    Future<StoreReadOutcome> list(String code) {
      transport.answer = (_) => throw refusal(code);
      return reads.pageList(strategyPublicId: strategy, account: owner);
    }

    Future<StoreReadOutcome> page(String code) {
      transport.answer = (_) => throw refusal(code);
      return reads.page(
        strategyPublicId: strategy,
        pagePublicId: 'p1',
        account: owner,
      );
    }

    Matcher refused(StoreReadRefusal refusal) => isA<StoreReadRefused>()
        .having((outcome) => outcome.refusal, 'refusal', refusal);
    Matcher lost(TransportFailure failure) => isA<StoreReadLost>()
        .having((outcome) => outcome.failure, 'failure', failure);
    Matcher gone(Matcher base) => isA<StoreReadAnswered>()
        .having((outcome) => outcome.base, 'base', base)
        .having((outcome) => outcome.point, 'point', _point);

    expect(
      await list('ACCOUNT_MISMATCH'),
      refused(StoreReadRefusal.accountMismatch),
    );
    expect(
      await list('UNAUTHENTICATED'),
      refused(StoreReadRefusal.unauthenticated),
    );
    expect(await list('FORBIDDEN'), refused(StoreReadRefusal.forbidden));
    expect(
      await list('CLIENT_UPGRADE_REQUIRED'),
      refused(StoreReadRefusal.upgradeRequired),
    );
    expect(await list('NOT_FOUND'), gone(isA<StrategyGone>()));
    expect(
      await page('NOT_FOUND'),
      gone(isA<PageGone>().having((gone) => gone.pagePublicId, 'page', 'p1')),
    );
    expect(await page('PAGE_STRATEGY_MISMATCH'), gone(isA<PageGone>()));
    expect(await page('FORBIDDEN'), refused(StoreReadRefusal.forbidden));
    expect(await list('RATE_LIMITED'), lost(TransportFailure.network));
    expect(
      storeReadOutcomeOfError(
        TimeoutException('slow'),
        gone: const StrategyGone(),
        point: null,
      ),
      lost(TransportFailure.timeout),
    );
    expect(
      storeReadOutcomeOfError(
        const FormatException('bad'),
        gone: const StrategyGone(),
        point: null,
      ),
      lost(TransportFailure.malformedAnswer),
    );
  });
}
