import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_support.dart';

void main() {
  test('an add whose answer was lost is not sent again once the server has '
      'forgotten it, when the device clock went back two days since', () {
    final server = Server();
    final client = Client()..must(reconnected());
    client.read(initialRows());
    client.clock = now;
    client.edit(elementAdd('add', elementId: 'x'));
    final attempt = client.claim(['add']);
    server.apply(clientId, client.lastSent().single);
    client.must(
      TransportFailed(attempt, TransportFailure.timeout, at: client.at),
    );
    const passed = Duration(days: 30, hours: 1);
    client.elapsed += passed;
    client.clock = now.add(passed).subtract(const Duration(days: 2));
    client.must(
      ServerTimeHeld(
        heldServerTime + passed.inMilliseconds,
        at: client.elapsed,
        session: client.queue.session.number,
        point: tick(),
      ),
    );
    expect(server.rows.element('x'), isA<LiveElement>());
    expect(client.view('add').sendable, isFalse);
  });
}
