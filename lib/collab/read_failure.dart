import 'package:icarus/collab/cloud_sync_error_message.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';

enum ReadFailure {
  sessionBroke,
  upgradeRequired,
  gone,
  shareLinkRevoked,
  refused,
  inconclusive;

  bool get settled => this != inconclusive;
}

ReadFailure readFailureOf(Object error, {required bool readsAsSignedIn}) {
  if (isTypedConvexUnauthenticatedError(error)) {
    return readsAsSignedIn ? ReadFailure.sessionBroke : ReadFailure.refused;
  }
  if (isClientUpgradeRequiredError(error)) return ReadFailure.upgradeRequired;
  if (isTypedConvexNotFoundError(error)) return ReadFailure.gone;
  if (isShareLinkRevokedError(error)) return ReadFailure.shareLinkRevoked;
  if (isTypedConvexForbiddenError(error) || isAccountMismatchError(error)) {
    return ReadFailure.refused;
  }
  return ReadFailure.inconclusive;
}
