import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus_library/icarus_library.dart';

import 'server_fixtures.dart' show servedAccount, strategyId;
import 'sender_world.dart';

void main() {
  for (final (answered, answer) in <(String, void Function(World))>[
    (
      'a viewer\'s answer',
      (world) => world.server.roles[strategyId] = StoreReadRole.viewer,
    ),
    (
      'an answer that the strategy no longer exists',
      (world) =>
          world.server.overrideRead = (call) => call.account == servedAccount
              ? StoreReadAnswered(
                  const StrategyGone(),
                  point: world.server.stamp(),
                )
              : null,
    ),
  ]) {
    test(
        '$answered to one account\'s adoption leaves the request another '
        'account made while the connection was looked up', () {
      inWorld(
        (world) {
          answer(world);
          final firstRole = world.server.roles[strategyId];
          var switched = false;
          world.server.lookup = () async {
            if (!switched) {
              switched = true;
              world.server
                ..roles.remove(strategyId)
                ..overrideRead = null
                ..owners[strategyId] = otherAccount;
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
          expect(
            world.server.readCalls.first.role,
            firstRole ?? StoreReadRole.owner,
            reason: 'the first read was answered with the role the case needs',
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
}
