import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_ordering_rules_test.dart'
    show arrivalAt, connectedOn, listWithout, pageA, pointAt;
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
}
