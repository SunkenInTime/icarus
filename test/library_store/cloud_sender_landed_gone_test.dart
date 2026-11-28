import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/library_store/call_governor.dart';
import 'package:icarus/library_store/stall_exits.dart';
import 'package:icarus_library/icarus_library.dart';

import 'server_fixtures.dart'
    show secondPage, servedAccount, serverRows, strategyId;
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
      'my edit that names no page, landed after a teammate wrote the item, '
      'whose page then leaves while the item moves to another page, makes '
      'no read over five hours, across an app start and a reconnect, and '
      'the next read of the page the item is on retires it', () {
    final storage = MemoryStorage();
    final server = FakeServer();
    List<String> landed(World world) =>
        [for (final work in world.cloud().queue.landed) work.op.opId];
    late int quiet;
    inWorld(
      (world) {
        world.addServedStrategy();
        world.settle();
        world.strandMyEditOffItsPage();
        world.settle(const Duration(minutes: 2));
        expect(landed(world), ['merge-2']);
        expect(
          world.sender.waitingOn(strategyId),
          StallExit.landedItemNotShown,
        );
        quiet = server.readCalls.length;
        world.settle(const Duration(hours: 3));
        expect(server.readCalls.skip(quiet), isEmpty);
        expect(world.sender.couldNotResolve(strategyId), isNull);
      },
      storage: storage,
      server: server,
      addStrategy: false,
    );
    inWorld(
      (world) {
        expect(landed(world), ['merge-2']);
        world.settle(const Duration(hours: 1));
        world
          ..connection = null
          ..connection = 2;
        world.settle(const Duration(hours: 1));
        expect(server.readCalls.skip(quiet), isEmpty);
        expect(landed(world), ['merge-2']);
        expect(
          world.sender.waitingOn(strategyId),
          StallExit.landedItemNotShown,
        );
        world.sender
          ..liveOpened(strategyId, const ReadOfList())
          ..liveArrived(
            strategyId,
            const ReadOfList(),
            servedAccount,
            server.answerNow(ReadCall(strategyId, null, servedAccount)),
          );
        world.settle(const Duration(seconds: 1));
        expect(landed(world), ['merge-2']);
        world.show(secondPage().page.publicId);
        world.settle(const Duration(minutes: 1));
        expect(landed(world), isEmpty);
      },
      storage: storage,
      server: server,
      addStrategy: false,
    );
  });
}
