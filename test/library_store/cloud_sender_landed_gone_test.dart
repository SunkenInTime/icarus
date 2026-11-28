import 'package:flutter_test/flutter_test.dart';
import 'package:icarus_library/icarus_library.dart';

import 'server_fixtures.dart' show serverRows, strategyId;
import 'sender_world.dart';

void main() {
  test(
      'an item add that lands on a page a teammate deletes is retired once a '
      'read of that page shows it gone, and the sender stops reading for it',
      () {
    inWorld((world) {
      world.settle();
      final page =
          serverRows().elements.whereType<LiveElement>().first.pagePublicId;
      world.server.answerNext(strategyId, (call) async {
        final applied = world.server.applyAll(call);
        world.teammateDeletesPage(page);
        return applied;
      });
      world.commitAdds(1);
      world.settle(const Duration(minutes: 2));
      final reads = world.server.readCalls.length;
      world.settle(const Duration(hours: 1));
      expect(world.cloud().queue.landed, isEmpty);
      expect(world.server.readCalls.length - reads, lessThanOrEqualTo(1));
    });
  });

  test(
      'a move that names no page, landing on the row the store held, on a '
      'page a teammate deletes, is retired once a read of that page shows it '
      'gone, and the sender stops reading for it (on main it stayed, read for '
      '7 times an hour)', () {
    inWorld((world) {
      world.settle();
      final page =
          serverRows().elements.whereType<LiveElement>().first.pagePublicId;
      world.server.answerNext(strategyId, (call) async {
        final applied = world.server.applyAll(call);
        world.teammateDeletesPage(page);
        return applied;
      });
      world.commitMove(1);
      world.settle(const Duration(minutes: 2));
      final reads = world.server.readCalls.length;
      world.settle(const Duration(hours: 1));
      expect(world.cloud().queue.landed, isEmpty);
      expect(world.server.readCalls.length - reads, lessThanOrEqualTo(1));
    });
  });

  test(
      'known behaviour, open on #915: two moves that name no page land one '
      'after the other on the row the store held, then a teammate deletes '
      'the page; the second stays landed, and the page list is read for it '
      '7 times in the first hour and 6 an hour after, starting over at each '
      'app start, with the work kept in storage', () {
    final storage = MemoryStorage();
    final server = FakeServer();
    List<int> hourlyListReads(World world, int hours) => [
          for (var hour = 0; hour < hours; hour++)
            () {
              final from = server.readCalls.length;
              world.settle(const Duration(hours: 1));
              final calls = server.readCalls.skip(from).toList();
              expect(calls.every((call) => call.page == null), isTrue);
              return calls.length;
            }(),
        ];
    List<String> landed(World world) =>
        [for (final work in world.cloud().queue.landed) work.op.opId];
    inWorld(
      (world) {
        world.addServedStrategy();
        world.settle();
        final page =
            serverRows().elements.whereType<LiveElement>().first.pagePublicId;
        world.commitMove(1);
        world.settle(const Duration(seconds: 1));
        world.server.answerNext(strategyId, (call) async {
          final applied = world.server.applyAll(call);
          world.teammateDeletesPage(page);
          return applied;
        });
        world.commitMove(2);
        world.settle(const Duration(minutes: 2));
        expect(landed(world), ['move-2']);
        expect(hourlyListReads(world, 3), [7, 6, 6]);
        expect(landed(world), ['move-2']);
      },
      storage: storage,
      server: server,
      addStrategy: false,
    );
    inWorld(
      (world) {
        expect(landed(world), ['move-2']);
        expect(hourlyListReads(world, 2), [7, 6]);
        expect(landed(world), ['move-2']);
      },
      storage: storage,
      server: server,
      addStrategy: false,
    );
  });
}
