import 'dart:io';

import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/src/cloud/codec.dart' show shownPieceDigits;
import 'package:icarus_library/src/store/store.dart' show storeWork;
import 'package:icarus_library/take_cost.dart';
import 'package:test/test.dart';

const _charsAt3000 = {1: 45000, 2: 3000, 3: 600, 32: 300};

typedef StepCount = ({int decided, int rows, int pieces, int chars, int us});

Future<StepCount> counted(Future<void> Function() step) async {
  storeWork.reset();
  final watch = Stopwatch()..start();
  await step();
  return (
    decided: storeWork.rowsDecided,
    rows: storeWork.rowsWritten,
    pieces: storeWork.groupsWritten,
    chars: storeWork.groupCharsWritten,
    us: watch.elapsedMicroseconds,
  );
}

Future<Map<String, StepCount>> ownMove(Bench bench, int run) async {
  final move = bench.server.nextMove();
  final opId = 'count-move-$run';
  final seen = switch (await bench.store.readStrategy(takeStrategyId)) {
    Found(:final value) => value,
    final other => fail('the strategy could not be read: $other'),
  };
  final commit = await counted(
    () async => saved(
      await bench.store.commitAs(
        takeAccount,
        takeStrategyId,
        ElementPatchOp(
          opId: opId,
          elementPublicId: move.id,
          pagePublicId: takePageId,
          expectedElementRevision: move.revision,
          payload: move.payload,
        ),
        seen: seen,
      ),
      'an own move',
    ),
  );
  late Recorded claimed;
  final claim = await counted(() async {
    claimed = saved(
      await bench.store.record(takeAccount, takeStrategyId, [
        BatchClaimed(
          clientId: 'count-client',
          opIds: [opId],
          at: DateTime.now().toUtc(),
        ),
      ]),
      'claiming the move',
    );
  });
  final attempt = [
    for (final outcome in claimed.outcomes)
      if (outcome case ReportApplied(:final effects))
        ...effects.whereType<SendBatch>(),
  ].single.attempt;
  final answer = await counted(
    () async => applied(
      saved(
        await bench.store.record(takeAccount, takeStrategyId, [
          OpAnswered(
            attempt,
            AppliedAnswer(opId, revision: move.revision + 1, life: itemLife),
            point: nextStamp(),
          ),
        ]),
        'the applied answer',
      ),
      'the applied answer',
    ),
  );
  final landing = await counted(() => bench.take(bench.server.landed(move)));
  return {
    'commit': commit,
    'claim': claim,
    'answer': answer,
    'landing': landing,
  };
}

void main() {
  late bool checked;
  late Directory folder;
  setUp(() async {
    checked = shownTakesChecked;
    shownTakesChecked = false;
    folder = await Directory.systemTemp.createTemp('landing-count-');
  });
  tearDown(() async {
    shownTakesChecked = checked;
    await folder.delete(recursive: true);
  });

  for (final items in const [300, 3000]) {
    test('one moved item on a page of $items items: its landing decides '
        'fewer than 10 rows, writes 1 row and 1 results piece, and stays '
        'under ${_charsAt3000[shownPieceDigits]} characters; commit, claim '
        'and answer write no results', () async {
      final bench = await Bench.open(folder, items, 'count-$items');
      addTearDown(bench.close);
      for (var run = 0; run < 3; run++) {
        await ownMove(bench, run);
      }
      final steps = await ownMove(bench, 3);
      await bench.checkStored();
      final landing = steps['landing']!;
      expect(landing.decided, lessThan(10));
      expect(landing.rows, 1);
      expect(landing.pieces, 1);
      expect(landing.chars, lessThan(_charsAt3000[shownPieceDigits]!));
      for (final step in const ['commit', 'claim', 'answer']) {
        expect(steps[step]!.pieces, 0, reason: step);
        expect(steps[step]!.decided, 0, reason: step);
      }
      stdout.writeln(
        '$items items: ${[for (final MapEntry(:key, :value) in steps.entries) '$key ${value.decided} decided, ${value.rows} rows, ${value.pieces} pieces, ${value.chars} chars, ${(value.us / 1000).toStringAsFixed(2)} ms'].join('; ')}',
      );
    });
  }
}
