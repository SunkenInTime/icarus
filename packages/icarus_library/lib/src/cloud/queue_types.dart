part of 'queue.dart';

enum Standing { good, editAccessLost, upgradeRequired, deletedOnServer, held }

Standing standingOf(CloudQueue queue) => switch (queue.strategy) {
  StrategyFacts(presence: Presence.gone) => Standing.deletedOnServer,
  StrategyFacts(:final accessLostAt, :final accessConfirmedAt)
      when accessLostAt > accessConfirmedAt =>
    Standing.editAccessLost,
  StrategyFacts(upgradeTold: UpgradeToldTo(:final build))
      when build == queue.session.build =>
    Standing.upgradeRequired,
  StrategyFacts() => Standing.good,
};

Set<String> pagesOf(PendingOp entry) => {
  ...switch (entry.scope) {
    StrategyWide() => const <String>[],
    OnPage(:final pagePublicId) => [pagePublicId],
    Moving(:final from, :final to) => [from, to],
  },
  ...pagesNeeded(entry.op),
};

sealed class PendingState {
  const PendingState();
}

final class Waiting extends PendingState {
  const Waiting();

  @override
  bool operator ==(Object other) => other is Waiting;

  @override
  int get hashCode => (Waiting).hashCode;

  @override
  String toString() => 'waiting';
}

final class Sending extends PendingState {
  const Sending(this.attempt);

  final int attempt;

  @override
  bool operator ==(Object other) =>
      other is Sending && other.attempt == attempt;

  @override
  int get hashCode => Object.hash(Sending, attempt);

  @override
  String toString() => 'sending in $attempt';
}

final class RefusedAgain extends PendingState {
  const RefusedAgain({required this.refusals, required this.backoff});

  final int refusals;
  final Backoff backoff;

  @override
  bool operator ==(Object other) =>
      other is RefusedAgain &&
      other.refusals == refusals &&
      other.backoff == backoff;

  @override
  int get hashCode => Object.hash(RefusedAgain, refusals, backoff);

  @override
  String toString() => 'refused and sent again ($refusals refusals, $backoff)';
}

final class Unanswered extends PendingState {
  const Unanswered({
    required this.clientId,
    required this.firstSentAt,
    required this.failures,
    required this.backoff,
  });

  final String clientId;
  final DateTime firstSentAt;
  final int failures;
  final Backoff backoff;

  @override
  bool operator ==(Object other) =>
      other is Unanswered &&
      other.clientId == clientId &&
      other.firstSentAt == firstSentAt &&
      other.failures == failures &&
      other.backoff == backoff;

  @override
  int get hashCode =>
      Object.hash(Unanswered, clientId, firstSentAt, failures, backoff);

  @override
  String toString() => 'unanswered ($failures failures, $backoff)';
}

final class NeedsUser extends PendingState {
  const NeedsUser(this.reason);

  final UserReason reason;

  @override
  bool operator ==(Object other) =>
      other is NeedsUser && other.reason == reason;

  @override
  int get hashCode => Object.hash(NeedsUser, reason);

  @override
  String toString() => 'needs user: $reason';
}

sealed class Backoff {
  const Backoff();
}

final class RetryNow extends Backoff {
  const RetryNow();

  @override
  bool operator ==(Object other) => other is RetryNow;

  @override
  int get hashCode => (RetryNow).hashCode;

  @override
  String toString() => 'retry now';
}

final class RetryAfter extends Backoff {
  const RetryAfter(this.at, {required this.failedAt});

  final DateTime at;
  final DateTime failedAt;

  @override
  bool operator ==(Object other) =>
      other is RetryAfter && other.at == at && other.failedAt == failedAt;

  @override
  int get hashCode => Object.hash(RetryAfter, at, failedAt);

  @override
  String toString() => 'retry after ${at.toIso8601String()}';
}

sealed class UserReason {
  const UserReason();
}

final class RefusedByServer extends UserReason {
  const RefusedByServer(this.refusal);

  final ServerRefusal refusal;

  @override
  bool operator ==(Object other) =>
      other is RefusedByServer && other.refusal == refusal;

  @override
  int get hashCode => Object.hash(RefusedByServer, refusal);

  @override
  String toString() => '$refusal';
}

final class WindowClosed extends UserReason {
  const WindowClosed();

  @override
  bool operator ==(Object other) => other is WindowClosed;

  @override
  int get hashCode => (WindowClosed).hashCode;

  @override
  String toString() => 'the server may have forgotten whether it landed';
}

final class WrittenLongAgo extends UserReason {
  const WrittenLongAgo();

  @override
  bool operator ==(Object other) => other is WrittenLongAgo;

  @override
  int get hashCode => (WrittenLongAgo).hashCode;

  @override
  String toString() =>
      'written more than 29 days ago, too long to check against the server';
}

final class RetriesExhausted extends UserReason {
  const RetriesExhausted();

  @override
  bool operator ==(Object other) => other is RetriesExhausted;

  @override
  int get hashCode => (RetriesExhausted).hashCode;

  @override
  String toString() => 'retries exhausted';
}

final class DeleteHeld extends UserReason {
  const DeleteHeld(this.cause);

  final HeldDeleteCause cause;

  @override
  bool operator ==(Object other) => other is DeleteHeld && other.cause == cause;

  @override
  int get hashCode => Object.hash(DeleteHeld, cause);

  @override
  String toString() => 'page delete held (${cause.name})';
}

final class Oversized extends UserReason {
  const Oversized();

  @override
  bool operator ==(Object other) => other is Oversized;

  @override
  int get hashCode => (Oversized).hashCode;

  @override
  String toString() => 'oversized';
}

final class RefusedAsPageDeleted extends UserReason {
  const RefusedAsPageDeleted();

  @override
  bool operator ==(Object other) => other is RefusedAsPageDeleted;

  @override
  int get hashCode => (RefusedAsPageDeleted).hashCode;

  @override
  String toString() => 'refused because its page was deleted';
}

final class ChangedUnseen extends UserReason {
  const ChangedUnseen();

  @override
  bool operator ==(Object other) => other is ChangedUnseen;

  @override
  int get hashCode => (ChangedUnseen).hashCode;

  @override
  String toString() => 'changed by someone else since the user saw it';
}

final class ChangedSinceDrawn extends UserReason {
  const ChangedSinceDrawn(this.reason);

  final RejectionReason reason;

  @override
  bool operator ==(Object other) =>
      other is ChangedSinceDrawn && other.reason == reason;

  @override
  int get hashCode => Object.hash(ChangedSinceDrawn, reason);

  @override
  String toString() => 'changed since it was drawn: ${reason.wireName}';
}

final class RetiredFormat extends UserReason {
  const RetiredFormat();

  @override
  bool operator ==(Object other) => other is RetiredFormat;

  @override
  int get hashCode => (RetiredFormat).hashCode;

  @override
  String toString() => 'a format this build no longer sends';
}

sealed class Hold {
  const Hold();
}

final class BehindEntry extends Hold {
  const BehindEntry(this.opId, this.why);

  final String opId;
  final Dependency why;

  @override
  bool operator ==(Object other) =>
      other is BehindEntry && other.opId == opId && other.why == why;

  @override
  int get hashCode => Object.hash(BehindEntry, opId, why);

  @override
  String toString() => 'behind $opId (${why.name})';
}

enum Dependency {
  sameRow,
  strategyChange,
  pageChange,
  pageAdd,
  pageDelete,
  pageRestore,
  pageWork,
}

final class UntilRetryTime extends Hold {
  const UntilRetryTime(this.at);

  final DateTime at;

  @override
  bool operator ==(Object other) => other is UntilRetryTime && other.at == at;

  @override
  int get hashCode => Object.hash(UntilRetryTime, at);

  @override
  String toString() => 'until ${at.toIso8601String()}';
}

final class AwaitingResult extends Hold {
  const AwaitingResult(this.subject);

  final ResultSubject subject;

  @override
  bool operator ==(Object other) =>
      other is AwaitingResult && other.subject == subject;

  @override
  int get hashCode => Object.hash(AwaitingResult, subject);

  @override
  String toString() => 'awaiting a result for $subject';
}

sealed class ResultSubject {
  const ResultSubject();
}

final class RowResult extends ResultSubject {
  const RowResult(this.target, this.page);

  final Target target;
  final String? page;

  @override
  bool operator ==(Object other) =>
      other is RowResult && other.target == target && other.page == page;

  @override
  int get hashCode => Object.hash(RowResult, target, page);

  @override
  String toString() => '$target';
}

final class PageListResult extends ResultSubject {
  const PageListResult();

  @override
  bool operator ==(Object other) => other is PageListResult;

  @override
  int get hashCode => (PageListResult).hashCode;

  @override
  String toString() => 'the page list';
}

final class PageResult extends ResultSubject {
  const PageResult(this.page);

  final String page;

  @override
  bool operator ==(Object other) => other is PageResult && other.page == page;

  @override
  int get hashCode => Object.hash(PageResult, page);

  @override
  String toString() => 'page $page';
}

final class EntryView {
  EntryView(this.state, List<Hold> holds) : holds = List.unmodifiable(holds);

  final PendingState state;
  final List<Hold> holds;

  @override
  bool operator ==(Object other) =>
      other is EntryView &&
      other.state == state &&
      _sameHolds(other.holds, holds);

  @override
  int get hashCode => Object.hash(state, holds.length);

  static bool _sameHolds(List<Hold> a, List<Hold> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  bool get sendable =>
      holds.isEmpty &&
      switch (state) {
        Waiting() || Unanswered() || RefusedAgain() => true,
        Sending() || NeedsUser() => false,
      };
}

sealed class QueueEffect {
  const QueueEffect();
}

final class PageResultDeferred extends QueueEffect {
  const PageResultDeferred(this.page);

  final String page;

  @override
  bool operator ==(Object other) =>
      other is PageResultDeferred && other.page == page;

  @override
  int get hashCode => Object.hash(PageResultDeferred, page);

  @override
  String toString() => 'PageResultDeferred($page)';
}

final class StrategySetAside extends QueueEffect {
  const StrategySetAside(this.count);

  final int count;

  @override
  bool operator ==(Object other) =>
      other is StrategySetAside && other.count == count;

  @override
  int get hashCode => Object.hash(StrategySetAside, count);

  @override
  String toString() => 'StrategySetAside($count)';
}

final class SetAsideDiscarded extends QueueEffect {
  const SetAsideDiscarded(this.count);

  final int count;

  @override
  bool operator ==(Object other) =>
      other is SetAsideDiscarded && other.count == count;

  @override
  int get hashCode => Object.hash(SetAsideDiscarded, count);

  @override
  String toString() => 'SetAsideDiscarded($count)';
}

final class OpRemoved extends QueueEffect {
  const OpRemoved(this.opId, this.cause);

  final String opId;
  final RemovalCause cause;

  @override
  bool operator ==(Object other) =>
      other is OpRemoved && other.opId == opId && other.cause == cause;

  @override
  int get hashCode => Object.hash(OpRemoved, opId, cause);

  @override
  String toString() => 'OpRemoved($opId, $cause)';
}

final class SendBatch extends QueueEffect {
  SendBatch(
    this.attempt,
    this.clientId,
    List<StrategyOp> ops, {
    this.basis,
    this.strategyLife,
    Map<String, int> lives = const {},
  }) : ops = List.unmodifiable(ops),
       lives = Map.unmodifiable(lives);

  final int attempt;
  final String clientId;
  final List<StrategyOp> ops;
  final int? basis;
  final int? strategyLife;
  final Map<String, int> lives;

  @override
  String toString() =>
      'SendBatch($attempt, ${ops.map((op) => op.opId)}'
      '${basis == null ? '' : ', basis $basis'})';
}

final class SessionOpened extends QueueEffect {
  const SessionOpened(this.session);

  final int session;

  @override
  bool operator ==(Object other) =>
      other is SessionOpened && other.session == session;

  @override
  int get hashCode => Object.hash(SessionOpened, session);

  @override
  String toString() => 'SessionOpened($session)';
}

final class ReportTrashUnreadable extends QueueEffect {
  const ReportTrashUnreadable(this.problem);

  final String problem;

  @override
  bool operator ==(Object other) =>
      other is ReportTrashUnreadable && other.problem == problem;

  @override
  int get hashCode => Object.hash(ReportTrashUnreadable, problem);

  @override
  String toString() => 'ReportTrashUnreadable($problem)';
}

final class ReportSameOrderDiffers extends QueueEffect {
  const ReportSameOrderDiffers(this.page);

  final String? page;

  @override
  bool operator ==(Object other) =>
      other is ReportSameOrderDiffers && other.page == page;

  @override
  int get hashCode => Object.hash(ReportSameOrderDiffers, page);

  @override
  String toString() => 'ReportSameOrderDiffers(${page ?? 'the page list'})';
}

final class ReportReplacedWithoutLife extends QueueEffect {
  const ReportReplacedWithoutLife(this.attempt);

  final int attempt;

  @override
  bool operator ==(Object other) =>
      other is ReportReplacedWithoutLife && other.attempt == attempt;

  @override
  int get hashCode => Object.hash(ReportReplacedWithoutLife, attempt);

  @override
  String toString() => 'ReportReplacedWithoutLife($attempt)';
}

final class ReportUnauthenticated extends QueueEffect {
  const ReportUnauthenticated();

  @override
  String toString() => 'ReportUnauthenticated';
}

final class ReportAccountMismatch extends QueueEffect {
  const ReportAccountMismatch();

  @override
  String toString() => 'ReportAccountMismatch';
}

final class AnswerAdmitted extends QueueEffect {
  const AnswerAdmitted(this.attempt, {this.opId});

  final int attempt;
  final String? opId;

  @override
  bool operator ==(Object other) =>
      other is AnswerAdmitted && other.attempt == attempt && other.opId == opId;

  @override
  int get hashCode => Object.hash(AnswerAdmitted, attempt, opId);

  @override
  String toString() =>
      'AnswerAdmitted($attempt${opId == null ? '' : ', $opId'})';
}

final class HoldSendingForUpgrade extends QueueEffect {
  const HoldSendingForUpgrade();

  @override
  String toString() => 'HoldSendingForUpgrade';
}

sealed class RemovalCause {
  const RemovalCause();
}

final class Delivered extends RemovalCause {
  const Delivered(this.how);

  final Delivery how;

  @override
  bool operator ==(Object other) => other is Delivered && other.how == how;

  @override
  int get hashCode => Object.hash(Delivered, how);

  @override
  String toString() => 'Delivered(${how.name})';
}

enum Delivery { applied, alreadyThere, nothingToDo, alreadyAsWritten }

final class FoldedInto extends RemovalCause {
  const FoldedInto(this.opId);

  final String opId;

  @override
  bool operator ==(Object other) => other is FoldedInto && other.opId == opId;

  @override
  int get hashCode => Object.hash(FoldedInto, opId);

  @override
  String toString() => 'FoldedInto($opId)';
}

final class RemovedByUser extends RemovalCause {
  const RemovedByUser(this.action, this.landing);

  final UserRemoval action;
  final Landing landing;

  @override
  bool operator ==(Object other) =>
      other is RemovedByUser &&
      other.action == action &&
      other.landing == landing;

  @override
  int get hashCode => Object.hash(RemovedByUser, action, landing);

  @override
  String toString() => 'RemovedByUser(${action.name}, ${landing.name})';
}

enum UserRemoval { discarded, usedCloud, replacedByKeepMine }

sealed class Step {
  const Step(this.queue);

  final CloudQueue queue;
}

final class Stepped extends Step {
  Stepped(
    super.queue,
    List<QueueEffect> effects, {
    List<RowDecision> decisions = const [],
    this.tookResult = false,
  }) : effects = List.unmodifiable(effects),
       decisions = List.unmodifiable(decisions);

  final List<QueueEffect> effects;
  final List<RowDecision> decisions;
  final bool tookResult;
}

final class NotApplicable extends Step {
  NotApplicable(super.queue, this.why, {List<QueueEffect> effects = const []})
    : effects = List.unmodifiable(effects);

  final Inapplicable why;
  final List<QueueEffect> effects;
}

sealed class Inapplicable {
  const Inapplicable();
}

final class NoSuchOp extends Inapplicable {
  const NoSuchOp(this.opId);

  final String opId;

  @override
  String toString() => 'NoSuchOp($opId)';
}

final class NotInThatState extends Inapplicable {
  const NotInThatState(this.opId, this.view);

  final String opId;
  final String view;

  @override
  String toString() => 'NotInThatState($opId: $view)';
}

final class HeldBack extends Inapplicable {
  HeldBack(this.opId, List<Hold> holds) : holds = List.unmodifiable(holds);

  final String opId;
  final List<Hold> holds;

  @override
  String toString() => 'HeldBack($opId, $holds)';
}

final class NoSuchAttempt extends Inapplicable {
  const NoSuchAttempt(this.attempt);

  final int attempt;

  @override
  String toString() => 'NoSuchAttempt($attempt)';
}

final class NotInAttempt extends Inapplicable {
  const NotInAttempt(this.opId, this.attempt);

  final String opId;
  final int attempt;

  @override
  String toString() => 'NotInAttempt($opId, $attempt)';
}

final class NotOfAnotherLife extends Inapplicable {
  const NotOfAnotherLife();

  @override
  String toString() =>
      'an edit said to be of another life names the record\'s own life';
}

final class OpIdTaken extends Inapplicable {
  const OpIdTaken(this.opId);

  final String opId;

  @override
  String toString() => 'OpIdTaken($opId)';
}

final class AlreadyHeld extends Inapplicable {
  const AlreadyHeld(this.opId, this.heldAs);

  final String opId;
  final String heldAs;

  @override
  String toString() => 'AlreadyHeld($opId as $heldAs)';
}

final class NotJson extends Inapplicable {
  const NotJson(this.opId);

  final String opId;

  @override
  String toString() => 'NotJson($opId)';
}

final class StandingBlocks extends Inapplicable {
  const StandingBlocks(this.standing);

  final Standing standing;

  @override
  String toString() => 'StandingBlocks(${standing.name})';
}

final class OutOfOrder extends Inapplicable {
  const OutOfOrder(this.opId);

  final String opId;

  @override
  String toString() => 'OutOfOrder($opId)';
}

final class OtherClient extends Inapplicable {
  const OtherClient(this.opId, this.clientId);

  final String opId;
  final String clientId;

  @override
  String toString() => 'OtherClient($opId, $clientId)';
}

final class OtherEntity extends Inapplicable {
  const OtherEntity(this.opId);

  final String opId;

  @override
  String toString() => 'OtherEntity($opId)';
}

final class PageBeingRestored extends Inapplicable {
  const PageBeingRestored(this.pagePublicId);

  final String pagePublicId;

  @override
  String toString() => 'PageBeingRestored($pagePublicId)';
}

final class RowNotReadYet extends Inapplicable {
  const RowNotReadYet(this.opId, {required this.named, required this.held});

  final String opId;
  final Version? named;
  final Version? held;

  @override
  String toString() => 'RowNotReadYet($opId: named $named, held $held)';
}

final class RowGone extends Inapplicable {
  const RowGone(this.opId, {required this.held});

  final String opId;
  final Version? held;

  @override
  String toString() => 'RowGone($opId: held $held)';
}

final class RowChangedAgain extends Inapplicable {
  const RowChangedAgain(this.opId, {required this.shown, required this.held});

  final String opId;
  final Version? shown;
  final Version? held;

  @override
  String toString() => 'RowChangedAgain($opId: shown $shown, held $held)';
}

final class ReplacementOutOfScope extends Inapplicable {
  const ReplacementOutOfScope(this.opId);

  final String opId;

  @override
  String toString() => 'ReplacementOutOfScope($opId)';
}

final class StartedInAnotherLife extends Inapplicable {
  const StartedInAnotherLife();

  @override
  String toString() =>
      'a result read while this device held another life of the strategy';
}

final class OlderResult extends Inapplicable {
  const OlderResult();

  @override
  String toString() =>
      'a result read before one already taken, or of an earlier life';
}

final class SameResult extends Inapplicable {
  const SameResult();

  @override
  String toString() => 'a result at the point of one already taken';
}

final class AnswerAlreadyHandled extends Inapplicable {
  const AnswerAlreadyHandled(this.attempt);

  final int attempt;

  @override
  String toString() => 'attempt $attempt was already refused';
}

final class NothingSetAsideToDiscard extends Inapplicable {
  const NothingSetAsideToDiscard();

  @override
  String toString() => 'nothing is set aside';
}

final class NothingClaimed extends Inapplicable {
  const NothingClaimed();

  @override
  String toString() => 'NothingClaimed';
}

final class ConnectionAlreadyEnded extends Inapplicable {
  const ConnectionAlreadyEnded(this.generation);

  final Generation generation;

  @override
  String toString() => 'ConnectionAlreadyEnded($generation)';
}

final class FromAnEndedSession extends Inapplicable {
  const FromAnEndedSession(this.session);

  final int session;

  @override
  String toString() => 'FromAnEndedSession($session)';
}

bool leftItsPage(Iterable<LandedWork> landed, LandedWork work) =>
    work.shownWithoutSinceAnswer &&
    !landed.any(
      (later) => later.overwrites(work) && !later.shownWithoutSinceAnswer,
    );
