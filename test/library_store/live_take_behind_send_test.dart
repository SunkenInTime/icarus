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

double? _rotationHeld(World world, String elementId) {
  HeldOnPage? held;
  world.sender.store
      .heldOnPage(strategyId, pageId)
      .then((value) => held = value);
  world.async.flushMicrotasks();
  final row = held!.elements[elementId]! as LiveElement;
  return (row.payload.data.toJson() as Map)['rotation'] as double?;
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
      world.async.flushMicrotasks();
      final (looks, acts, arrived) =
          (world.sender.looks, world.sender.acts, world.async.elapsed);
      world.sender.liveArrived(
        strategyId,
        subject,
        servedAccount,
        world.server.answerNow(ReadCall(strategyId, pageId, servedAccount)),
      );
      world.async.flushMicrotasks();
      expect(
        _revisionHeld(world, element.publicId),
        greaterThan(before),
        reason: 'the live result waited behind the send',
      );
      expect(
        _rotationHeld(world, element.publicId),
        1.0,
        reason: 'the store holds the teammate\'s rotation',
      );
      expect(world.async.elapsed, arrived);
      expect(
        (world.sender.looks - looks, world.sender.acts - acts),
        (2, 1),
        reason: 'the live result is taken within one loop pass, the take its '
            'one act, and the second look the one every act asks for',
      );
      expect(world.server.calls, hasLength(1));
      world.sender.liveClosed(strategyId, subject);
      world.settle(const Duration(seconds: 30));
    });
  });
}
