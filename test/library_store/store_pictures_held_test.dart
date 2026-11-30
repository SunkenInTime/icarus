import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/library_store/store_pictures.dart';

import '../collab/strategy_copy_fixtures.dart' show imageRow;
import 'live_pages.dart';
import 'sender_world.dart';
import 'server_fixtures.dart' show pageId, strategyId;

void main() {
  test(
      'a picture a readable row shows is held, though another row on its '
      'page cannot be read', () {
    inWorld((world) {
      final rows = world.server.rows[strategyId]!;
      final first = jsonOf(rows.elementsOn(pageId).first);
      world.server.rows[strategyId] = rows.withRows([
        elementFrom({
          ...first,
          'publicId': 'image-1',
          'sortIndex': 50,
          'revision': 1,
          'createdAt': firstLife + 50,
          'payload': imageRow('image-1', pageId, 'pic-1')['payload'],
        }),
      ]);
      unreadableOnServer(world, 'unreadable-1');
      world.sender.liveOpened(strategyId, openPage);
      world.sender.adopt(strategyId);
      world.settle(const Duration(seconds: 1));
      deliver(world);

      PicturesHeld? answer;
      picturesHeld(world.store, strategyId, {'pic-1', 'pic-absent'})
          .then((value) => answer = value);
      world.async.flushMicrotasks();
      expect(answer?.holds('pic-1'), isTrue);
      expect(answer?.holds('pic-absent'), isNull);
    });
  });
}
