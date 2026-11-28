import 'dart:io';

import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/src/store/store.dart' show storeWork;
import 'package:icarus_library/src/store/summary.dart' show PageTally;
import 'package:icarus_library/take_cost.dart';
import 'package:test/test.dart';

typedef StepWork = ({
  int visible,
  int tallied,
  int itemsCompared,
  int highestCompared,
  int entriesCopied,
});

Future<StepWork> counted(Future<void> Function() step) async {
  storeWork.reset();
  shownWork.reset();
  await step();
  return (
    visible: storeWork.rowsMadeVisible,
    tallied: storeWork.rowsTallied,
    itemsCompared: shownWork.itemsCompared,
    highestCompared: shownWork.highestCompared,
    entriesCopied: shownWork.entriesCopied,
  );
}

Future<Map<String, StepWork>> ownMove(Bench bench, int run) async {
  final move = bench.server.nextMove();
  final opId = 'step-count-$run';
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
  final claimed = saved(
    await bench.store.record(takeAccount, takeStrategyId, [
      BatchClaimed(
        clientId: 'step-count-client',
        opIds: [opId],
        at: DateTime.now().toUtc(),
      ),
    ]),
    'claiming the move',
  );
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
  return {'commit': commit, 'applied answer': answer, 'landing': landing};
}

void main() {
  late bool checked;
  late Directory folder;
  setUp(() async {
    checked = shownTakesChecked;
    shownTakesChecked = false;
    folder = await Directory.systemTemp.createTemp('step-count-');
  });
  tearDown(() async {
    shownTakesChecked = checked;
    await folder.delete(recursive: true);
  });

  for (final items in const [300, 3000]) {
    test('one moved item on a page of $items items: commit, applied answer '
        'and landing each draw and tally at most 2 rows; the stored results '
        'still compare every item once per map that changed; a delete after '
        'them leaves the saved tally equal to a whole count', () async {
      final bench = await Bench.open(folder, items, 'steps-$items');
      addTearDown(bench.close);
      for (var run = 0; run < 3; run++) {
        await ownMove(bench, run);
      }
      final steps = await ownMove(bench, 3);
      final doomed = bench.server
          .read()
          .elements
          .whereType<LiveElement>()
          .firstWhere((row) => row.publicId != bench.server.lastMove.$1);
      saved(
        await bench.store.commitAs(
          takeAccount,
          takeStrategyId,
          ElementDeleteOp(
            opId: 'step-count-delete',
            elementPublicId: doomed.publicId,
            pagePublicId: takePageId,
            expectedElementRevision: doomed.revision,
          ),
          seen: switch (await bench.store.readStrategy(takeStrategyId)) {
            Found(:final value) => value,
            final other => fail('the strategy could not be read: $other'),
          },
        ),
        'a delete',
      );
      final listed = switch (bench.store.library) {
        LibraryOpen(:final list) => list.strategies.single.tallies[takePageId],
        LibraryShut(:final failure) => fail('the library is shut: $failure'),
      };
      await bench.checkStored();
      final page = switch (await bench.store.readPage(
        takeStrategyId,
        takePageId,
      )) {
        Found(:final value) => value,
        final other => fail('the page could not be read: $other'),
      };
      expect(
        listed?.toJson(),
        PageTally.count(
          elements: page.elements,
          lineupGroups: page.lineupGroups,
        ).toJson(),
      );
      expect(listed!.items, items - 1);
      for (final MapEntry(key: step, value: work) in steps.entries) {
        expect(work.visible, inInclusiveRange(1, 2), reason: step);
        expect(work.tallied, inInclusiveRange(1, 2), reason: step);
        expect(
          work.itemsCompared,
          lessThanOrEqualTo(6 * items + 12),
          reason: step,
        );
        expect(
          work.highestCompared,
          lessThanOrEqualTo(2 * items + 6),
          reason: step,
        );
        expect(
          work.entriesCopied,
          lessThanOrEqualTo(7 * items + 60),
          reason: step,
        );
      }
      expect(steps['commit']!.itemsCompared, 0);
      expect(steps['commit']!.highestCompared, 0);
      expect(steps['commit']!.entriesCopied, 0);
      stdout.writeln(
        '$items items: ${[for (final MapEntry(:key, :value) in steps.entries) '$key: ${value.visible} drawn, ${value.tallied} tallied, ${value.itemsCompared} result entries and ${value.highestCompared} highest versions compared, ${value.entriesCopied} entries copied into shown results'].join('; ')}',
      );
    });
  }
}
