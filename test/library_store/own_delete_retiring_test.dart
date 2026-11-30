import 'package:flutter_test/flutter_test.dart';
import 'package:icarus_library/icarus_library.dart';

import 'sender_world.dart';
import 'server_fixtures.dart' show pageId, strategyId;

List<String> pageReadsSince(World world, int from) => [
      for (final call in world.server.readCalls.skip(from))
        if (call.strategyId == strategyId && call.page != null)
          'page ${call.page} at ${call.at}',
    ];

void main() {
  test(
      'a delete of mine that a result has shown deleted is never read again '
      'to retire it, and undoing it still puts the row back', () {
    inWorld((world) {
      final drawn = world.firstElement();
      world.commitElementDelete('drop');
      world.settle();
      expect(world.cloud().queue.entries, isEmpty);
      world.show(pageId);
      expect(
        world.server.rows[strategyId]!.element(drawn.publicId),
        isA<DeletedElement>(),
      );
      final deleted = revisionOf(
        world.server.rows[strategyId]!.element(drawn.publicId)!,
      )!;
      final readsBefore = world.server.readCalls.length;

      world.settle(const Duration(hours: 1));

      expect(pageReadsSince(world, readsBefore), isEmpty);

      world.commit([
        ElementAddOp(
          opId: 'back',
          elementPublicId: drawn.publicId,
          pagePublicId: drawn.pagePublicId,
          payload: drawn.payload,
          sortIndex: drawn.sortIndex,
          expectedElementRevision: deleted,
        ),
      ]);
      world.settle();

      expect(world.cloud().queue.entries, isEmpty);
      expect(
        world.server.rows[strategyId]!.element(drawn.publicId),
        isA<LiveElement>(),
      );
    });
  });
}
