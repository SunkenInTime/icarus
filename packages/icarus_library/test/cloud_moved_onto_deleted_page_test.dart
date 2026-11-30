import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_support.dart';

void sendAndAnswer(Client client, Server server, String id) {
  final attempt = client.claim([id]);
  for (final op in client.lastSent()) {
    client.must(OpAnswered(attempt, server.apply(clientId, op), point: tick()));
  }
}

void main() {
  test('I delete page A and move an item from page B to my new page C; a '
      'read then shows a teammate had moved that item to page A, so the item '
      'goes with page A until I answer: the delete and the move each ask me, '
      'and the move holds where I last put the item', () {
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
    final mine = ElementPatchOp(
      opId: 'move',
      elementPublicId: 'e3',
      expectedElementRevision: item.revision,
      pagePublicId: 'page-c',
      payload: item.payload,
      sortIndex: 0,
    );
    client.edit(mine);
    expect(client.visible.element('e3')!.pagePublicId, 'page-c');
    client.base = server.rows;
    client.arrive(headerReadOf(server.rows));
    client.arrive(pageReadOf(server.rows, 'page-a'));
    expect(client.visible.element('e3')!.pagePublicId, 'page-a');
    expect(client.visible.page('page-a'), isA<TrashedPage>());
    sendAndAnswer(client, server, 'add');
    expect(client.view('drop').state, const NeedsUser(ChangedUnseen()));
    sendAndAnswer(client, server, 'move');
    expect(
      client.view('move').state,
      isA<NeedsUser>().having(
        (state) => state.reason,
        'reason',
        isA<RefusedByServer>().having(
          (reason) => reason.refusal,
          'refusal',
          isA<RejectedByServer>().having(
            (refusal) => refusal.reason,
            'reason',
            RejectionReason.revisionMismatch,
          ),
        ),
      ),
    );
    expect((client.queue.entry('move')! as PendingOp).op, mine);
    expect(server.rows.element('e3')!.pagePublicId, 'page-a');
  });
}
