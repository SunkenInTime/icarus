import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/library_store/call_governor.dart';
import 'package:icarus_library/icarus_library.dart';

import 'sender_world.dart';
import 'server_fixtures.dart' show pageId, servedAccount, strategyId;

int _revisionHeld(World world, String elementId) {
  Reading<PageContent>? read;
  world.store.readPage(strategyId, pageId).then((value) => read = value);
  world.async.flushMicrotasks();
  final rows = (read! as Found<PageContent>).value.elements;
  return (rows.firstWhere((row) => row.publicId == elementId)
          as ReadableElementRow)
      .revision;
}

void main() {
  test(
      'a teammate\'s change arriving live while a send waits on a slow answer '
      'is taken into the store at once, not after the send', () {
    inWorld((world) {
      const slow = Duration(seconds: 20);
      world.server.answerNext(strategyId, (call) async {
        await Future<void>.delayed(slow);
        return world.server.applyAll(call);
      });
      final element = world.firstElement();
      world.commitMove(1);
      world.settle(const Duration(seconds: 1));
      expect(world.server.calls, isNotEmpty);
      final before = _revisionHeld(world, element.publicId);
      world.teammateRotates(1);
      const subject = ReadOfPage(pageId);
      world.sender.liveOpened(strategyId, subject);
      final arrived = world.async.elapsed;
      world.sender.liveArrived(
        strategyId,
        subject,
        servedAccount,
        world.server.answerNow(ReadCall(strategyId, pageId, servedAccount)),
      );
      Duration? taken;
      for (var step = 0; step < 300 && taken == null; step++) {
        world.settle(const Duration(milliseconds: 100));
        if (_revisionHeld(world, element.publicId) > before) {
          taken = world.async.elapsed - arrived;
        }
      }
      expect(
        taken,
        lessThan(const Duration(seconds: 1)),
        reason: 'the live result waited behind the send for $taken',
      );
      world.sender.liveClosed(strategyId, subject);
      world.settle(const Duration(seconds: 30));
    });
  });
}
