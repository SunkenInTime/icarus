import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/store_batch.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus/library_store/call_governor.dart';
import 'package:icarus_library/icarus_library.dart';

import 'sender_world.dart';
import 'server_fixtures.dart' show pageId, servedAccount, strategyId;

List<String> pageReadsSince(World world, int from) => [
      for (final call in world.server.readCalls.skip(from))
        if (call.strategyId == strategyId && call.page != null)
          'page ${call.page} at ${call.at}',
    ];

Row? inStore(World world, String id) {
  Reading<PageContent>? read;
  world.store.readPage(strategyId, pageId).then((value) => read = value);
  world.async.flushMicrotasks();
  return (read! as Found<PageContent>)
      .value
      .elements
      .where((row) => row.publicId == id)
      .firstOrNull;
}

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

  test(
      'a teammate putting back my settled delete on a page I have left is '
      'not read until I watch the page again, and that answer shows the row '
      'and clears my record of the delete', () {
    inWorld((world) {
      final drawn = world.firstElement();
      world.commitElementDelete('drop');
      world.settle();
      world.show(pageId);
      final deleted = revisionOf(
        world.server.rows[strategyId]!.element(drawn.publicId)!,
      )!;
      world.server.teammate(
        strategyId,
        ElementAddOp(
          opId: 'theirs',
          elementPublicId: drawn.publicId,
          pagePublicId: drawn.pagePublicId,
          payload: drawn.payload,
          sortIndex: drawn.sortIndex,
          expectedElementRevision: deleted,
        ),
      );
      final readsBefore = world.server.readCalls.length;

      world.settle(const Duration(hours: 1));

      expect(pageReadsSince(world, readsBefore), isEmpty);
      expect(inStore(world, drawn.publicId), isA<DeletedElement>());
      expect(world.cloud().queue.landed, hasLength(1));

      world.show(pageId);

      expect(inStore(world, drawn.publicId), isA<LiveElement>());
      expect(world.cloud().queue.landed, isEmpty);
    });
  });

  test(
      'a teammate\'s add on a page I have left is not read until I watch '
      'the page again', () {
    inWorld((world) {
      final drawn = world.firstElement();
      world.server.teammate(
        strategyId,
        ElementAddOp(
          opId: 'theirs',
          elementPublicId: 'added-by-teammate',
          pagePublicId: drawn.pagePublicId,
          payload: drawn.payload,
          sortIndex: drawn.sortIndex + 1,
        ),
      );
      final readsBefore = world.server.readCalls.length;

      world.settle(const Duration(hours: 1));

      expect(pageReadsSince(world, readsBefore), isEmpty);
      expect(inStore(world, 'added-by-teammate'), isNull);

      world.show(pageId);

      expect(inStore(world, 'added-by-teammate'), isA<LiveElement>());
    });
  });

  test(
      'I delete a page, the answer is lost, and the page reads as gone before '
      'any page list: a rename of the next page lands without asking, and '
      'nothing is read over and over', () {
    inWorld((world) {
      world.secondPageOnServer();
      world.recordRead([world.server.headerOf(strategyId)]);
      world.show(pageId);
      world.show('p2');
      world.server.answerNext(strategyId, (call) async {
        world.server.applyAll(call);
        return const StoreBatchLost(TransportFailure.network, 'lost');
      });
      world.server.overrideRead = (call) =>
          const StoreReadLost(TransportFailure.network, 'held by the test');
      const subject = ReadOfPage(pageId);
      world.sender.liveOpened(strategyId, subject);
      world.commitPageDelete('drop', pageId);
      world.settle(const Duration(milliseconds: 500));
      expect(world.server.appliedTimes.values, [1]);
      world.sender.liveArrived(
        strategyId,
        subject,
        servedAccount,
        StoreReadAnswered(
          const PageGone(pageId),
          point: world.server.stamp(),
          role: StoreReadRole.owner,
        ),
      );
      world.async.flushMicrotasks();
      final drawn = world.rowOf(
        (content) => content.pages.whereType<LivePage>().single,
      );
      expect(drawn.publicId, 'p2');
      world.commit([
        PagePatchOp(
          opId: 'rename',
          pagePublicId: 'p2',
          expectedPageRevision: drawn.revision,
          name: 'Retake',
        ),
      ]);
      world.server.overrideRead = null;
      final readsBefore = world.server.readCalls.length;

      world.settle(const Duration(hours: 1));

      expect(world.cloud().queue.entries, isEmpty);
      expect(
        (world.server.rows[strategyId]!.page('p2')! as LivePage).name,
        'Retake',
      );
      expect(
        [for (final call in world.server.readCalls.skip(readsBefore)) '$call'],
        ['list', 'list'],
      );
    });
  });
}
