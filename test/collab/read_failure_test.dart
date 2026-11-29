import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/cloud_sync_error_message.dart';
import 'package:icarus/collab/generated/convex_error_codes.dart';
import 'package:icarus/collab/read_failure.dart';
import 'package:icarus/collab/transport/convex_transport.dart';

void main() {
  ConvexFunctionException refusal(String code) =>
      ConvexFunctionException.fromTransport(
        ConvexTransportError(rawCode: code, message: 'refused'),
      );

  for (final (error, signedIn, expected) in <(Object, bool, ReadFailure)>[
    (refusal('UNAUTHENTICATED'), true, ReadFailure.sessionBroke),
    (refusal('UNAUTHENTICATED'), false, ReadFailure.refused),
    (refusal(clientUpgradeRequiredCode), true, ReadFailure.upgradeRequired),
    (refusal('NOT_FOUND'), true, ReadFailure.gone),
    (refusal('SHARE_LINK_REVOKED'), true, ReadFailure.shareLinkRevoked),
    (refusal('FORBIDDEN'), true, ReadFailure.refused),
    (refusal('ACCOUNT_MISMATCH'), true, ReadFailure.refused),
    (refusal('INTERNAL_ERROR'), true, ReadFailure.inconclusive),
    (refusal('RATE_LIMITED'), true, ReadFailure.inconclusive),
    (
      refusal('A_CODE_THIS_CLIENT_DOES_NOT_KNOW'),
      true,
      ReadFailure.inconclusive
    ),
    (TimeoutException('no answer'), true, ReadFailure.inconclusive),
    (StateError('the read broke'), true, ReadFailure.inconclusive),
  ]) {
    test('$error, signed in $signedIn, is $expected', () {
      expect(readFailureOf(error, readsAsSignedIn: signedIn), expected);
      expect(expected.settled, expected != ReadFailure.inconclusive);
    });
  }
}
