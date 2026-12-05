import 'dart:io';

import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_arrival_order_test.dart' as arrival;
import 'shown_take_model_test.dart' as model;
import 'shown_take_reference.dart';

void main() {
  late ReferenceChecks checks;
  late bool checked;
  setUp(() {
    checks = ReferenceChecks();
    checked = shownTakesChecked;
    shownTakesSeen = checks.watch;
  });
  tearDown(() {
    shownTakesSeen = null;
    shownTakesChecked = checked;
  });

  test('smoke: checked and unchecked shown take agree on representative seeds', () {
    shownTakesChecked = false;
    for (var seed = 1; seed <= 5; seed++) {
      model.runSeed(seed, 80);
      expect(checks.problems, isEmpty, reason: 'seed $seed');
    }
    final scenario = arrival.Scenario(1)..build();
    for (final order in arrival.orders(scenario.facts)) {
      final delivery = arrival.Delivery(scenario.start);
      for (final fact in order) {
        delivery.deliver(fact);
      }
    }
    expect(checks.problems, isEmpty);
  });

  test('over the shown take model, every page take gives the shown results '
      'today\'s take gives, and every decision it made but those for rows '
      'whose page, revision and life did not change', () {
    shownTakesChecked = false;
    final seeds =
        int.tryParse(Platform.environment['REFERENCE_SEEDS'] ?? '') ?? 500;
    for (var seed = 1; seed <= seeds; seed++) {
      model.runSeed(seed, 120);
      expect(checks.problems, isEmpty, reason: 'seed $seed');
    }
    stdout.writeln(
      '${checks.pageTakes} page takes and ${checks.otherTakes} others; '
      '${checks.decisionsKept} decisions kept, ${checks.unchangedDropped} '
      'unchanged rows no longer decided',
    );
    expect(seeds, greaterThan(0));
    expect(checks.pageTakes, greaterThan(seeds * 80));
    expect(checks.unchangedDropped, greaterThan(seeds * 260));
  }, tags: 'stress');

  test('over the arrival-order model, every page take gives the shown '
      'results today\'s take gives, and every decision it made but those for '
      'rows whose page, revision and life did not change', () {
    final seeds = arrival.seedsPerFamily * arrival.families;
    for (var seed = 1; seed <= seeds; seed++) {
      final scenario = arrival.Scenario(seed)..build();
      for (final order in arrival.orders(scenario.facts)) {
        final delivery = arrival.Delivery(scenario.start);
        for (final fact in order) {
          delivery.deliver(fact);
        }
      }
      expect(checks.problems, isEmpty, reason: 'seed $seed');
    }
    stdout.writeln(
      '${checks.pageTakes} page takes and ${checks.otherTakes} others; '
      '${checks.decisionsKept} decisions kept, ${checks.unchangedDropped} '
      'unchanged rows no longer decided',
    );
    expect(checks.pageTakes, greaterThan(130000));
    expect(checks.unchangedDropped, greaterThan(150000));
  }, tags: 'stress');
}
