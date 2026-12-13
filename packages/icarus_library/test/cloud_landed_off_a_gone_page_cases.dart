import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_ordering_rules_cases.dart'
    show answerTime, arrivalAt, connectedOn, listWithout, pageA, pointAt;
import 'cloud_support.dart';

Client readA() {
  final client = connectedOn();
  client.must(arrivalAt(client, headerReadOf(initialRows()), pointAt(2)));
  client.must(arrivalAt(client, pageA(), pointAt(3)));
  return client;
}

void landMine(Client client, {required int revision, int at = 10}) {
  client.edit(
    movePatch('mine', x: 40, merge: FieldMerge(fields: ['position'])),
  );
  final attempt = client.claim(['mine']);
  client.must(
    OpAnswered(
      attempt,
      AppliedAnswer('mine', revision: revision, life: fixtureLife),
      point: pointAt(at),
    ),
  );
}

bool landedMine(Client client) =>
    client.queue.landed.any((work) => work.op.opId == 'mine');

void main() {
  group('my edit of an item, naming no page, landed on the row the store '
      'held, and the item\'s page then left the live list', () {
    test('a not-found read of the page after my answer retires it', () {
      final client = readA();
      landMine(client, revision: 2);
      expect(landedMine(client), isTrue);
      client.must(arrivalAt(client, const PageGone('page-a'), pointAt(11)));
      expect(landedMine(client), isFalse);
    });

    test('a page list without the page after my answer retires it', () {
      final client = readA();
      landMine(client, revision: 2);
      client.must(
        arrivalAt(client, listWithout(initialRows(), 'page-a'), pointAt(11)),
      );
      expect(landedMine(client), isFalse);
    });

    test('a not-found ordered after my answer but delivered before it '
        'retires it when the answer arrives', () {
      final client = readA();
      client.edit(
        movePatch('mine', x: 40, merge: FieldMerge(fields: ['position'])),
      );
      final attempt = client.claim(['mine']);
      client.must(arrivalAt(client, const PageGone('page-a'), pointAt(11)));
      client.must(
        OpAnswered(
          attempt,
          const AppliedAnswer('mine', revision: 2, life: fixtureLife),
          point: pointAt(10),
        ),
      );
      expect(landedMine(client), isFalse);
    });
  });

  test('a teammate moves the item to page B after my edit landed, then page '
      'A leaves: my work is retired, and the next read of page B draws the '
      'item there with my edit in it, with nothing left waiting', () {
    final client = readA();
    landMine(client, revision: 2);
    final mine = withOp(
      initialRows(),
      movePatch('mine', x: 40, merge: FieldMerge(fields: ['position'])),
    );
    final moved = withOp(
      mine,
      ElementPatchOp(
        opId: 'their-move',
        elementPublicId: 'e1',
        expectedElementRevision: 2,
        pagePublicId: 'page-b',
        payload: (mine.element('e1')! as LiveElement).payload,
        sortIndex: 5,
      ),
    );
    client.must(arrivalAt(client, listWithout(moved, 'page-a'), pointAt(11)));
    expect(landedMine(client), isFalse);
    expect(client.queue.shown.rows, isNot(contains(const ElementTarget('e1'))));
    client.must(arrivalAt(client, pageReadOf(moved, 'page-b'), pointAt(12)));
    final held = client.queue.shown.rows[const ElementTarget('e1')]!;
    expect(held.page, 'page-b');
    expect(held.revision, 3);
    expect(held.digest, rowDigest(moved.element('e1')!));
    expect(
      (moved.element('e1')! as LiveElement).payload,
      (mine.element('e1')! as LiveElement).payload,
    );
    expect(client.queue.landed, isEmpty);
    expect(client.queue.entries, isEmpty);
  });

  test('I move an item from page B to page A and back, both moves land, and '
      'page B goes: the item is not drawn on page A, and neither move is '
      'left waiting', () {
    final client = connectedOn();
    client.must(arrivalAt(client, headerReadOf(initialRows()), pointAt(2)));
    client.must(
      arrivalAt(client, pageReadOf(initialRows(), 'page-b'), pointAt(3)),
    );
    for (final (opId, page, revision) in [
      ('there', 'page-a', 2),
      ('back', 'page-b', 3),
    ]) {
      client.edit(
        movePatch(opId, elementId: 'e3', expected: revision - 1, pageId: page),
      );
      client.must(
        OpAnswered(
          client.claim([opId]),
          AppliedAnswer(opId, revision: revision, life: fixtureLife),
          point: pointAt(8 + revision),
        ),
      );
    }
    expect(client.queue.landed, hasLength(2));
    client.must(arrivalAt(client, const PageGone('page-b'), pointAt(20)));
    expect(client.visible.elementsOn('page-a').map((row) => row.publicId), [
      'e1',
      'e2',
    ]);
    expect(client.queue.landed, isEmpty);
  });

  Client movedToA() {
    final client = connectedOn();
    client.must(arrivalAt(client, headerReadOf(initialRows()), pointAt(2)));
    client.must(
      arrivalAt(client, pageReadOf(initialRows(), 'page-b'), pointAt(3)),
    );
    client.edit(movePatch('there', elementId: 'e3', pageId: 'page-a'));
    client.must(
      OpAnswered(
        client.claim(['there']),
        AppliedAnswer('there', revision: 2, life: fixtureLife),
        point: pointAt(10),
      ),
    );
    return client;
  }

  test('I move an item from page B to page A and back, and page B goes '
      'before the answer to the move back arrives: the item is not drawn '
      'on page A, and neither move is left waiting', () {
    final client = movedToA();
    client.edit(
      movePatch('back', elementId: 'e3', expected: 2, pageId: 'page-b'),
    );
    final attempt = client.claim(['back']);
    client.must(arrivalAt(client, const PageGone('page-b'), pointAt(20)));
    client.must(
      OpAnswered(
        attempt,
        AppliedAnswer('back', revision: 3, life: fixtureLife),
        point: pointAt(11),
      ),
    );
    expect(client.visible.elementsOn('page-a').map((row) => row.publicId), [
      'e1',
      'e2',
    ]);
    expect(client.queue.landed, isEmpty);
  });

  test('I move an item from page B to page A, a reorder naming page B '
      'lands after it, and page B goes: the item stays drawn on page A', () {
    final client = movedToA();
    client.edit(
      const ElementReorderOp(
        opId: 'order',
        elementPublicId: 'e3',
        pagePublicId: 'page-b',
        sortIndex: 5,
        expectedElementRevision: 2,
      ),
    );
    client.must(
      OpAnswered(
        client.claim(['order']),
        AppliedAnswer('order', revision: 3, life: fixtureLife),
        point: pointAt(11),
      ),
    );
    client.must(arrivalAt(client, const PageGone('page-b'), pointAt(20)));
    expect(
      client.visible.elementsOn('page-a').map((row) => row.publicId),
      contains('e3'),
    );
  });

  group('a removal is after my answer only by the answer\'s own test, order '
      'and server time', () {
    test('a removal with a later order but an earlier server time than my '
        'answer, as after a reconnect, does not retire it', () {
      final client = readA();
      landMine(client, revision: 2);
      client.must(
        arrivalAt(
          client,
          const PageGone('page-a'),
          pointAt(11, time: answerTime + 5, later: 1),
        ),
      );
      expect(landedMine(client), isTrue);
    });

    test('the same removal with a server time at or after my answer retires '
        'it', () {
      final client = readA();
      landMine(client, revision: 2);
      client.must(
        arrivalAt(
          client,
          const PageGone('page-a'),
          pointAt(11, time: answerTime + 10, later: 1),
        ),
      );
      expect(landedMine(client), isFalse);
    });
  });

  group('it is kept when the store cannot tell my edit landed on the row it '
      'held', () {
    test('a teammate wrote the item before my edit landed (my answer is two '
        'past the row the store held), so it may have moved first', () {
      final client = readA();
      landMine(client, revision: 3);
      client.must(arrivalAt(client, const PageGone('page-a'), pointAt(11)));
      expect(landedMine(client), isTrue);
    });

    test('the page left before my answer', () {
      final client = readA();
      landMine(client, revision: 2, at: 12);
      client.must(arrivalAt(client, const PageGone('page-a'), pointAt(11)));
      expect(landedMine(client), isTrue);
    });
  });

  group('several of my edits of the item land one after the other on the '
      'row the store held, before any read, and the page then leaves', () {
    String idOf(int n) => n == 1 ? 'mine' : 'mine-$n';

    ElementPatchOp myEdit(int n) => movePatch(
      idOf(n),
      expected: n,
      x: 40.0 + 10 * (n - 1),
      merge: FieldMerge(fields: ['position']),
    );

    void pageAGone(Client client) =>
        client.must(arrivalAt(client, const PageGone('page-a'), pointAt(11)));

    void land(
      Client client,
      int count, {
      List<Object>? steps,
      int Function(int n)? revision,
    }) {
      client.edit(myEdit(1));
      var attempt = client.claim([idOf(1)]);
      if (count > 1) client.edit(myEdit(2));
      for (final step in steps ?? [for (var n = 1; n <= count; n++) n]) {
        if (step case final int n) {
          client.must(
            OpAnswered(
              attempt,
              AppliedAnswer(
                idOf(n),
                revision: revision?.call(n) ?? n + 1,
                life: fixtureLife,
              ),
              point: pointAt(5 + n),
            ),
          );
          if (n < count) attempt = client.claim([idOf(n + 1)]);
          if (n + 2 <= count) client.edit(myEdit(n + 2));
        } else {
          pageAGone(client);
        }
      }
    }

    StrategyRowSet withEdits(int count) => [
      for (var n = 1; n <= count; n++) myEdit(n),
    ].fold(initialRows(), withOp);

    const item = ElementTarget('e1');

    test('the queue holds my second edit back until the first is answered, '
        'so my answers come in the order I made the edits', () {
      final client = readA();
      client.edit(myEdit(1));
      client.claim([idOf(1)]);
      client.edit(myEdit(2));
      final second = client.step(
        BatchClaimed(clientId: clientId, opIds: [idOf(2)], at: client.at),
      );
      expect((second as NotApplicable).why, isA<HeldBack>());
    });

    for (final (name, steps) in <(String, List<Object>)>[
      ('both answers, then the removal', [1, 2, 'gone']),
      ('the removal delivered between the answers', [1, 'gone', 2]),
      ('the removal delivered before both answers', ['gone', 1, 2]),
    ]) {
      test('two edits, $name: both are retired', () {
        final client = readA();
        land(client, 2, steps: steps);
        expect(client.queue.landed, isEmpty);
        expect(client.queue.shown.rows, isNot(contains(item)));
        expect(
          client.queue.shown.tombstones[item]?.held,
          versionOfRow(withEdits(2).element('e1')!),
        );
      });
    }

    test('three edits in a row are all retired', () {
      final client = readA();
      land(client, 3, steps: [1, 2, 3, 'gone']);
      expect(client.queue.landed, isEmpty);
      expect(
        client.queue.shown.tombstones[item]?.held,
        versionOfRow(withEdits(3).element('e1')!),
      );
    });

    test('the landed work visited latest first still retires both: the '
        'rule keeps settling until nothing more settles', () {
      final client = readA();
      land(client, 2);
      final queue = client.queue;
      client.queue = CloudQueue(
        entries: queue.entries,
        attempts: queue.attempts,
        landed: queue.landed.reversed.toList(),
        nextAttempt: queue.nextAttempt,
        nextSession: queue.nextSession,
        shown: queue.shown,
        strategy: queue.strategy,
        session: queue.session,
      );
      expect([for (final work in client.queue.landed) work.revision], [3, 2]);
      pageAGone(client);
      expect(client.queue.landed, isEmpty);
      expect(
        client.queue.shown.tombstones[item]?.held,
        versionOfRow(withEdits(2).element('e1')!),
      );
    });

    test('a read of page A from before it left, showing the item at the '
        'row the store held, below both my edits, is turned away', () {
      final client = readA();
      land(client, 2, steps: [1, 2, 'gone']);
      final late = client.step(
        arrivalAt(client, pageReadOf(initialRows(), 'page-a'), pointAt(9)),
      );
      expect(late, isA<NotApplicable>());
      expect(client.queue.shown.rows, isNot(contains(item)));
      final removed = client.queue.shown.tombstones[item]!;
      final before = ResultOrder(
        session: removed.order.session,
        client: removed.order.client,
        snapshot: removed.order.snapshot - 1,
      );
      expect(removed.keepsOut(initialRows().element('e1')!, before), isTrue);
    });

    test('an answer that was not my write (the server already held what I '
        'wrote, one past the row the store held) is kept, and the marker '
        'stays at the row the store held', () {
      final client = readA();
      client.edit(myEdit(1));
      final attempt = client.claim([idOf(1)]);
      client.must(
        OpAnswered(
          attempt,
          NoopAnswer(
            idOf(1),
            revision: 2,
            replay: NoopReplay.notApplied,
            life: fixtureLife,
          ),
          point: pointAt(6),
        ),
      );
      expect(client.queue.landed.single.own, isFalse);
      pageAGone(client);
      expect([for (final work in client.queue.landed) work.op.opId], ['mine']);
      expect(
        client.queue.shown.tombstones[item]?.held,
        versionOfRow(initialRows().element('e1')!),
      );
    });

    test('a teammate\'s write between my two edits keeps the second', () {
      final client = readA();
      land(client, 2, steps: [1, 2, 'gone'], revision: (n) => n == 1 ? 2 : 4);
      expect(
        [for (final work in client.queue.landed) work.op.opId],
        ['mine-2'],
      );
    });

    test('a read of page A from before it left, showing the item with only '
        'my first edit, arrives late and is dropped, and the marker keeps '
        'out any row of the item at or below my second edit\'s revision from '
        'a result started before the removal', () {
      final client = readA();
      land(client, 2, steps: [1, 2, 'gone']);
      final late = client.step(
        arrivalAt(client, pageReadOf(withEdits(1), 'page-a'), pointAt(8)),
      );
      expect(late, isA<NotApplicable>());
      expect(client.queue.shown.rows, isNot(contains(item)));
      final removed = client.queue.shown.tombstones[item]!;
      final before = ResultOrder(
        session: removed.order.session,
        client: removed.order.client,
        snapshot: removed.order.snapshot - 1,
      );
      expect(removed.keepsOut(withEdits(1).element('e1')!, before), isTrue);
      expect(removed.keepsOut(withEdits(2).element('e1')!, before), isTrue);
    });

    test('a read of page A on a later connection, whose server time is '
        'before my second answer, waits for that session\'s page list, and '
        'the list without A leaves the item out', () {
      final client = readA();
      land(client, 2, steps: [1, 2, 'gone']);
      final late = client.step(
        arrivalAt(
          client,
          pageReadOf(withEdits(1), 'page-a'),
          pointAt(12, time: answerTime + 6, later: 1),
        ),
      );
      expect(
        (late as Stepped).effects,
        contains(const PageResultDeferred('page-a')),
      );
      expect(client.queue.shown.rows, isNot(contains(item)));
      client.must(
        arrivalAt(
          client,
          listWithout(initialRows(), 'page-a'),
          pointAt(13, later: 1),
        ),
      );
      expect(client.queue.shown.rows, isNot(contains(item)));
    });

    group('the page brought back brings the item back at the revision it '
        'left with, which the marker now holds', () {
      test('the marker keeps out that row only from a result started before '
          'the removal', () {
        final client = readA();
        land(client, 2, steps: [1, 2, 'gone']);
        final removed = client.queue.shown.tombstones[item]!;
        final row = withEdits(2).element('e1')!;
        expect(removed.held, versionOfRow(row));
        ResultOrder moved(int by) => ResultOrder(
          session: removed.order.session,
          client: removed.order.client,
          snapshot: removed.order.snapshot + by,
        );
        expect(removed.keepsOut(row, moved(-1)), isTrue);
        expect(removed.keepsOut(row, removed.order), isFalse);
        expect(removed.keepsOut(row, moved(1)), isFalse);
      });

      for (final (name, removal) in <(String, ArrivedBase)>[
        ('its not-found', const PageGone('page-a')),
        ('a page list without it', listWithout(initialRows(), 'page-a')),
      ]) {
        test('after $name, a page list with the page again and then a read '
            'of the page, both stamped after the removal, take the item at '
            'that revision', () {
          final client = readA();
          land(client, 2);
          client.must(arrivalAt(client, removal, pointAt(11)));
          expect(client.queue.landed, isEmpty);
          expect(
            client.queue.shown.tombstones[item]?.held,
            versionOfRow(withEdits(2).element('e1')!),
          );
          client.must(
            arrivalAt(client, headerReadOf(withEdits(2)), pointAt(12)),
          );
          client.must(
            arrivalAt(client, pageReadOf(withEdits(2), 'page-a'), pointAt(13)),
          );
          final held = client.queue.shown.rows[item]!;
          expect(held.page, 'page-a');
          expect(held.revision, 3);
          expect(held.digest, rowDigest(withEdits(2).element('e1')!));
          expect(client.queue.shown.tombstones, isNot(contains(item)));
          expect(client.queue.landed, isEmpty);
        });
      }
    });
  });
}
