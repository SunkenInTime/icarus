import 'package:icarus/library_store/sender_store.dart';
import 'package:icarus/library_store/storage_failure_words.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus_library/icarus_library.dart';

enum _Weight { warning, error }

typedef _Key = (String kind, String strategyId, String? detail);

final class _Problem {
  const _Problem(
    this.key,
    this.message, {
    this.weight = _Weight.warning,
    String? source,
  }) : _source = source;

  final _Key key;
  final String message;
  final _Weight weight;
  final String? _source;

  String get source => _source ?? 'libraryStore.${key.$1}';
}

final class StoreProblemLog {
  StoreProblemLog._();

  static const problemsKept = 1000;
  static final _ofStore = Expando<StoreProblemLog>();

  static StoreProblemLog of(LibraryStore store) =>
      _ofStore[store] ??= StoreProblemLog._();

  final _logged = <_Key>{};

  void reported(SenderReport report) => _problemsIn(report).forEach(_log);

  void stalled(String strategyId, StoreTrouble trouble) {
    if (_troubleProblem(strategyId, trouble) case final problem?) _log(problem);
  }

  void lostAnswer(String strategyId, StorageFailure failure) => _log(
        _Problem(
          _troubleKey(strategyId, 'storeShut', failure),
          'The library store lost the answer to a cloud write for '
          '$strategyId, which may have landed: '
          '${storageFailureWords(failure, StoreStep.saveInDoubt)} '
          '(${storageFailureName(failure)})',
          weight: _Weight.error,
          source: 'libraryStore.lostAnswer',
        ),
      );

  void _log(_Problem problem) {
    if (!_logged.add(problem.key)) return;
    if (_logged.length > problemsKept) _logged.remove(_logged.first);
    switch (problem.weight) {
      case _Weight.warning:
        AppErrorReporter.reportWarning(
          problem.message,
          source: problem.source,
          promptUser: false,
        );
      case _Weight.error:
        AppErrorReporter.reportError(
          problem.message,
          source: problem.source,
          promptUser: false,
        );
    }
  }
}

List<_Problem> _problemsIn(SenderReport report) => switch (report) {
      EventsWritten(:final strategyId, :final effects) => [
          for (final effect in effects)
            if (_effectProblem(strategyId, effect) case final problem?) problem,
        ],
      SessionOpenedFor() || ReadRecorded() || BatchSentAs() => const [],
      EventNotApplied(:final strategyId, :final declined) => [
          _declinedProblem(strategyId, declined),
        ],
      UncheckedWithoutBasis(:final strategyId, :final batch) => [
          _Problem(
            ('uncheckedWithoutBasis', strategyId, null),
            'Attempt ${batch.attempt} of strategy $strategyId went out with '
            '${batch.unchecked.length} unchecked op(s) and no basis, and '
            'the server refused it for that',
            weight: _Weight.error,
          ),
        ],
      StoredRowsRefused(:final strategyId, :final refusal) => [
          _Problem(
            ('storedRowsRefused', strategyId, '${refusal.serial}'),
            'The rows stored for strategy $strategyId disagree with its cloud '
            'queue, so the store holds it (refusal ${refusal.serial})',
            weight: _Weight.error,
          ),
        ],
      StoredResultsDroppedReport(:final strategyId, :final dropped) => [
          _Problem(
            ('storedResultsDropped', strategyId, dropped.group),
            'The stored results ${dropped.group} of strategy $strategyId '
            'could not be read, so the store dropped them and starts its '
            'results again from the rows it holds',
          ),
        ],
      StoredTrashUnreadableReport(:final strategyId) => [
          _trashUnreadable(strategyId),
        ],
      HeldRowsNotRead(:final strategyId) => [
          _Problem(
            ('heldRowsNotRead', strategyId, null),
            'The rows the store holds for a watched page of strategy '
            '$strategyId could not be read, so its next answer is decoded '
            'whole',
          ),
        ],
      WriteNotMade(:final strategyId, :final trouble) => [
          if (_troubleProblem(strategyId, trouble) case final problem?) problem,
        ],
    };

typedef _Decline = ({String key, String text});

_Problem _declinedProblem(String strategyId, Inapplicable declined) {
  final (:key, :text) = _declineWords(declined);
  return _Problem(
    ('eventNotApplied', strategyId, key),
    'The cloud queue of strategy $strategyId did not apply an event: $text',
  );
}

_Decline _kindOnly(String kind) => (key: kind, text: kind);

_Decline _declineWords(Inapplicable declined) => switch (declined) {
      NoSuchOp() => _kindOnly('NoSuchOp'),
      NotInThatState() => _kindOnly('NotInThatState'),
      HeldBack() => _kindOnly('HeldBack'),
      NoSuchAttempt(:final attempt) => (
          key: 'NoSuchAttempt',
          text: 'NoSuchAttempt(attempt $attempt)'
        ),
      NotInAttempt(:final attempt) => (
          key: 'NotInAttempt',
          text: 'NotInAttempt(attempt $attempt)'
        ),
      NotOfAnotherLife() => _kindOnly('NotOfAnotherLife'),
      OpIdTaken() => _kindOnly('OpIdTaken'),
      AlreadyHeld() => _kindOnly('AlreadyHeld'),
      NotJson() => _kindOnly('NotJson'),
      StandingBlocks(:final standing) => _kindOnly(
          'StandingBlocks(${standing.name})',
        ),
      OutOfOrder() => _kindOnly('OutOfOrder'),
      OtherClient() => _kindOnly('OtherClient'),
      OtherEntity() => _kindOnly('OtherEntity'),
      PageBeingRestored(:final pagePublicId) => _kindOnly(
          'PageBeingRestored(page $pagePublicId)',
        ),
      RowNotReadYet(:final named, :final held) => (
          key: 'RowNotReadYet',
          text: 'RowNotReadYet(named $named, held $held)',
        ),
      RowGone(:final held) => (key: 'RowGone', text: 'RowGone(held $held)'),
      RowChangedAgain(:final shown, :final held) => (
          key: 'RowChangedAgain',
          text: 'RowChangedAgain(shown $shown, held $held)',
        ),
      ReplacementOutOfScope() => _kindOnly('ReplacementOutOfScope'),
      StartedInAnotherLife() => _kindOnly('StartedInAnotherLife'),
      OlderResult() => _kindOnly('OlderResult'),
      SameResult() => _kindOnly('SameResult'),
      AnswerAlreadyHandled(:final attempt) => (
          key: 'AnswerAlreadyHandled',
          text: 'AnswerAlreadyHandled(attempt $attempt)',
        ),
      NothingSetAsideToDiscard() => _kindOnly('NothingSetAsideToDiscard'),
      NothingClaimed() => _kindOnly('NothingClaimed'),
      ConnectionAlreadyEnded(:final generation) => (
          key: 'ConnectionAlreadyEnded',
          text: 'ConnectionAlreadyEnded(${generation.client}.'
              '${generation.connection})',
        ),
      FromAnEndedSession(:final session) => (
          key: 'FromAnEndedSession',
          text: 'FromAnEndedSession(session $session)',
        ),
    };

_Problem? _effectProblem(String strategyId, QueueEffect effect) =>
    switch (effect) {
      PageResultDeferred() ||
      StrategySetAside() ||
      SetAsideDiscarded() ||
      OpRemoved() ||
      SendBatch() ||
      SessionOpened() ||
      AnswerAdmitted() ||
      HoldSendingForUpgrade() =>
        null,
      ReportTrashUnreadable() => _trashUnreadable(strategyId),
      ReportSameOrderDiffers(:final page) => _Problem(
          ('sameOrderDiffers', strategyId, page),
          'The server sent two results for '
          '${page == null ? 'the page list' : 'page $page'} of strategy '
          '$strategyId stamped at the same order with different contents',
          weight: _Weight.error,
        ),
      ReportReplacedWithoutLife(:final attempt) => _Problem(
          ('replacedWithoutLife', strategyId, null),
          'The server refused attempt $attempt of strategy $strategyId as '
          'replaced without naming the life that replaced it',
          weight: _Weight.error,
        ),
      ReportUnauthenticated() => _Problem(
          ('unauthenticated', strategyId, null),
          'The server did not take the sign-in for strategy $strategyId, so '
          'sending waits for the next sign-in',
        ),
      ReportAccountMismatch() => _Problem(
          ('accountMismatch', strategyId, null),
          'The server found another account signed in than the one cloud '
          'work for strategy $strategyId was made as, so sending waits for '
          'the next sign-in',
        ),
    };

_Problem _trashUnreadable(String strategyId) => _Problem(
      ('trashUnreadable', strategyId, null),
      'The trash of strategy $strategyId could not be read',
    );

_Key _troubleKey(
  String strategyId,
  String kind,
  StorageFailure? failure,
) =>
    (
      'trouble',
      strategyId,
      failure == null ? kind : '$kind ${storageFailureName(failure)}',
    );

_Problem? _troubleProblem(String strategyId, StoreTrouble trouble) {
  final failure = trouble.failure;
  if (failure is StoreClosed) return null;
  final (kind, words) = switch (trouble) {
    NotWrittenNow() => ('notWrittenNow', 'could not be written now'),
    StrategyHeld() => ('strategyHeld', 'is held'),
    ResultNotStored() => (
        'resultNotStored',
        'met a server result the store would not keep',
      ),
    StoreShut() => ('storeShut', 'stopped because the store shut'),
  };
  return _Problem(
    _troubleKey(strategyId, kind, failure),
    'Cloud work for strategy $strategyId $words'
    '${failure == null ? '' : ' (${storageFailureName(failure)})'}',
  );
}
