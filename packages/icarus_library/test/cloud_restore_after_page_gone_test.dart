import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_support.dart';

void sendAndAnswer(Client client, Server server, List<String> ids) {
  final attempt = client.claim(ids);
  for (final op in client.lastSent()) {
    client.must(OpAnswered(attempt, server.apply(clientId, op), point: tick()));
  }
}

void main() {
  test('a page added behind this device\'s queued restore lands without '
      'asking, after a page result shows the restored page still gone', () {
    final server = Server();
    final client = Client()..must(reconnected());
    client.read(initialRows());
    client.edit(
      onVisible(
        client.visible,
        pageDelete('del', 'page-b', expected: client.visible.strategy.revision),
      ),
    );
    sendAndAnswer(client, server, ['del']);
    client.edit(const PageRestoreOp(opId: 'back', pagePublicId: 'page-b'));
    client.arrive(const PageGone('page-b'));
    client.base = withoutPage(client.base, 'page-b');
    client.edit(
      pageAdd(
        'add',
        'page-c',
        expected: client.visible.strategy.revision,
        sortIndex: client.visible.pages.whereType<LivePage>().length,
      ),
    );
    for (var round = 0; round < 6; round++) {
      expect(client.view('add').state, isNot(isA<NeedsUser>()));
      final ids = [
        for (final entry in client.queue.entries)
          if (client.view(entry.id).sendable) entry.id,
      ];
      if (ids.isNotEmpty) sendAndAnswer(client, server, ids);
      client.read(server.rows);
      if (client.queue.entries.isEmpty) break;
    }
    expect(client.queue.entries, isEmpty);
    expect(server.rows.page('page-b'), isA<LivePage>());
    expect(server.rows.page('page-c'), isA<LivePage>());
  });
}
