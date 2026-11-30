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
  test(
    'a page rename waiting for a page list newer than my answer on its '
    'page is derived again when the strategy-gone answer reaches that '
    'answer, so its view matches one derived afresh',
    () {
      final server = Server();
      final client = Client()..must(reconnected());
      client.read(initialRows());
      client.edit(
        const PagePatchOp(
          opId: 'first',
          pagePublicId: 'page-b',
          expectedPageRevision: 1,
          name: 'B1',
        ),
      );
      sendAndAnswer(client, server, ['first']);
      client.edit(
        const PagePatchOp(
          opId: 'second',
          pagePublicId: 'page-b',
          expectedPageRevision: 2,
          name: 'B2',
        ),
      );
      client.arrive(headerReadOf(server.rows));
      client.edit(elementAdd('add', pageId: 'page-b'));
      sendAndAnswer(client, server, ['add']);
      expect(client.view('second').holds, isNotEmpty);
      client.arrive(const StrategyGone());
      final queue = client.queue;
      final afresh = CloudQueue(
        entries: queue.entries,
        attempts: queue.attempts,
        landed: queue.landed,
        nextAttempt: queue.nextAttempt,
        nextSession: queue.nextSession,
        shown: queue.shown,
        strategy: queue.strategy,
        session: queue.session,
      );
      expect(
        '${entryViews(queue, now)['second']!.holds}',
        '${entryViews(afresh, now)['second']!.holds}',
      );
      expect(entryViews(queue, now), entryViews(afresh, now));
      expect(Tally.of(queue, now), Tally.of(afresh, now));
    },
    skip:
        '#847 seed 70721: StrategyGone moves the seen point of the page list without a change build() acts on; red until the fix',
  );
}
