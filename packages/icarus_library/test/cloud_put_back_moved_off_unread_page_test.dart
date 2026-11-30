import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_support.dart';

void main() {
  test('an item put back and then moved to a page whose content is known '
      'stays drawn there when its first page\'s content is forgotten', () {
    final server = Server();
    final client = Client()..must(reconnected());
    client.read(initialRows());
    client.edit(
      onVisible(
        client.visible,
        pageDelete('del', 'page-b', expected: client.visible.strategy.revision),
      ),
    );
    client.edit(const PageRestoreOp(opId: 'back', pagePublicId: 'page-b'));
    final attempt = client.claim(['del']);
    client.must(
      OpAnswered(
        attempt,
        server.apply(clientId, client.lastSent().single),
        point: tick(),
      ),
    );
    client.edit(elementAdd('add', elementId: 'x', pageId: 'page-b'));
    final added = client.visible.element('x')! as LiveElement;
    client.edit(
      elementDelete(
        'remove',
        elementId: 'x',
        pageId: 'page-b',
        expected: added.revision,
      ),
    );
    client.edit(
      ElementAddOp(
        opId: 'put-back',
        elementPublicId: 'x',
        pagePublicId: 'page-b',
        payload: added.payload,
        sortIndex: added.sortIndex,
        expectedElementRevision: added.revision + 1,
      ),
    );
    final putBack = client.visible.element('x')! as LiveElement;
    client.edit(
      movePatch(
        'move',
        elementId: 'x',
        expected: putBack.revision,
        pageId: 'page-a',
      ),
    );
    expect(
      client.visible.element('x'),
      isA<LiveElement>().having((row) => row.pagePublicId, 'page', 'page-a'),
    );
    client.arrive(headerReadOf(server.rows));
    expect(client.queue.shown.content.containsKey('page-a'), isTrue);
    expect(
      client.visible.element('x'),
      isA<LiveElement>().having((row) => row.pagePublicId, 'page', 'page-a'),
    );
  });
}
