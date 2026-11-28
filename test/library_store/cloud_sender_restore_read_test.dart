import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/library_store/call_governor.dart';
import 'package:icarus_library/icarus_library.dart';

import 'server_fixtures.dart' show pageId, servedAccount, strategyId;
import 'sender_world.dart';

void undoMyPageDelete(World world) {
  world.secondPageOnServer();
  world.sender.adopt(strategyId);
  world.settle();
  world
    ..show(pageId)
    ..show('p2');
  world.sender.hold('the delete and its undo');
  world.commitPageDelete('drop', 'p2');
  world.commit([const PageRestoreOp(opId: 'undo', pagePublicId: 'p2')]);
  expect(world.cloud().queue.shown.content.keys, contains('p2'));
}

List<String> pageReads(World world, int from) => [
      for (final call in world.server.readCalls.skip(from))
        if (call.page case final page?) page,
    ];

void main() {
  test(
      'a restore that lands over the page\'s held content owes one read of '
      'the page, and the sender makes it', () {
    inWorld(
      (world) {
        undoMyPageDelete(world);
        final before = world.server.readCalls.length;
        world.sender.release();
        world.settle(const Duration(seconds: 30));
        expect(world.cloud().queue.entries, isEmpty);
        expect(pageReads(world, before), contains('p2'));
        expect(owedReads(world.cloud().queue), isEmpty);
      },
      addStrategy: false,
    );
  });

  test(
      'with the page\'s watch open, its live result after the answer pays '
      'that read, and the sender makes none', () {
    inWorld(
      (world) {
        undoMyPageDelete(world);
        const watch = ReadOfPage('p2');
        world.sender.liveOpened(strategyId, watch);
        final before = world.server.readCalls.length;
        world.sender.release();
        for (var step = 0;
            step < 100 && world.cloud().queue.entries.isNotEmpty;
            step++) {
          world.async.elapse(const Duration(milliseconds: 50));
        }
        expect(world.cloud().queue.entries, isEmpty);
        expect(
            owedReads(world.cloud().queue), contains(const PageResult('p2')));
        world.sender.liveArrived(
          strategyId,
          watch,
          servedAccount,
          world.server.answerNow(ReadCall(strategyId, 'p2', servedAccount)),
        );
        world.settle(const Duration(seconds: 30));
        expect(owedReads(world.cloud().queue), isEmpty);
        expect(pageReads(world, before), isNot(contains('p2')));
        world.sender.liveClosed(strategyId, watch);
        world.settle();
      },
      addStrategy: false,
    );
  });
}
