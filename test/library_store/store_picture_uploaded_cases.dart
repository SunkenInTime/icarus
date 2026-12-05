import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus_library/icarus_library.dart';

import 'live_pages.dart';
import 'sender_world.dart';
import 'server_fixtures.dart' show pageId, servedAccount, strategyId;

void main() {
  test(
      'a page answer listing an uploaded picture, with the time the app reads '
      'from the server, is stored with the picture', () {
    inWorld((world) {
      world.sender.liveOpened(strategyId, openPage);
      world.sender.adopt(strategyId);
      world.settle(const Duration(seconds: 1));
      final page = remotePageOf(world);
      final uploadedAt = DateTime.fromMillisecondsSinceEpoch(1795992018216);
      world.sender.livePageArrived(
        strategyId,
        openPage,
        servedAccount,
        LivePageAnswer(
          RemotePageSnapshot(
            page: page.page,
            content: page.content,
            elements: page.elements,
            lineups: page.lineups,
            assetsById: {
              'pic-1': RemoteImageAsset(
                publicId: 'pic-1',
                provider: 'r2',
                uploadStatus: 'active',
                fileExtension: '.png',
                mimeType: 'image/png',
                width: 64,
                height: 64,
                byteSize: 1200,
                uploadedAt: uploadedAt,
                url: 'https://images.example/pic-1.png',
                legacyStoragePath: null,
              ),
            },
          ),
          pagePublicId: pageId,
          point: world.server.stamp(),
        ),
      );
      world.settle();

      Reading<PageContent>? read;
      world.store.readPage(strategyId, pageId).then((value) => read = value);
      world.async.flushMicrotasks();
      final content = (read! as Found<PageContent>).value.content;
      expect(
        content is ContentShown
            ? content.pictures['pic-1']?.uploadedAt?.millisecondsSinceEpoch
            : null,
        uploadedAt.millisecondsSinceEpoch,
      );
    }, addStrategy: true);
  });
}
