import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/store_reads.dart';

import 'server_fixtures.dart' show servedAccount, strategyId;
import 'sender_world.dart';

void main() {
  test(
      'a viewer\'s answer to one account\'s adoption leaves the request another '
      'account made while the connection was looked up', () {
    inWorld(
      (world) {
        world.server.roles[strategyId] = StoreReadRole.viewer;
        var switched = false;
        world.server.lookup = () async {
          if (!switched) {
            switched = true;
            world.server.roles.remove(strategyId);
            world.server.owners[strategyId] = otherAccount;
            world.signIn(otherAccount);
            world.sender.adopt(strategyId);
          }
          return (
            client: world.server.client,
            connection: world.server.connection,
          );
        };
        world.sender.adopt(strategyId);
        world.settle(const Duration(seconds: 5));
        expect(switched, isTrue, reason: 'the lookup was made');
        expect(
          world.server.readCalls.map((call) => call.account),
          [servedAccount, otherAccount],
          reason: 'the second account\'s adoption reads its page list',
        );
        expect(world.holds(), isTrue);
        expect(
          [
            for (final stored in world.sender.store.strategies())
              if (stored.id == strategyId) stored.ownerAccount,
          ],
          [otherAccount],
        );
      },
      addStrategy: false,
    );
  });
}
