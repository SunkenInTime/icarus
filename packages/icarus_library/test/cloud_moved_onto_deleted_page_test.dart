import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_support.dart';

void main() {
  test('I delete page A and move an item from page B to my new page C; a '
      'read then shows a teammate had moved that item to page A, and the '
      'item is still drawn on page C, where the model expects it', () {
    final server = Server();
    final client = Client()..must(reconnected());
    client.read(server.rows);
    final item = server.rows.element('e3')! as LiveElement;
    server.rows = withOp(
      server.rows,
      ElementPatchOp(
        opId: 'their-move',
        elementPublicId: 'e3',
        expectedElementRevision: item.revision,
        pagePublicId: 'page-a',
        payload: item.payload,
        sortIndex: 5,
      ),
    );
    client.edit(pageAdd('add', 'page-c'));
    client.edit(pageDelete('drop', 'page-a'));
    client.edit(
      ElementPatchOp(
        opId: 'move',
        elementPublicId: 'e3',
        expectedElementRevision: item.revision,
        pagePublicId: 'page-c',
        payload: item.payload,
        sortIndex: 0,
      ),
    );
    expect(client.visible.element('e3')!.pagePublicId, 'page-c');
    client.base = server.rows;
    client.arrive(headerReadOf(server.rows));
    client.arrive(pageReadOf(server.rows, 'page-a'));
    expect(client.visible.element('e3')!.pagePublicId, 'page-c');
  });
}
