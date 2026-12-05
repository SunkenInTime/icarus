import 'dart:io';

import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/src/store/store.dart' show keptChecks;
import 'package:test/test.dart';

import 'cloud_store_model_test.dart' as store_model;
import 'cloud_take_store_model_test.dart' as take_model;

int seedsFrom(String name, int byDefault) =>
    int.tryParse(Platform.environment[name] ?? '') ?? byDefault;

void main() {
  late bool checked;
  setUp(() {
    checked = shownTakesChecked;
    shownTakesChecked = true;
    keptChecks
      ..summaries = 0
      ..rows = 0;
  });
  tearDown(() => shownTakesChecked = checked);

  test('smoke: kept summary matches recounting touched pages', () async {
    await store_model.runSeed(1, 80);
    await take_model.runSeed(1, 60);
    expect(keptChecks.summaries, greaterThan(50));
    expect(keptChecks.rows, greaterThan(50));
  });

  test('over the store model, every summary kept by changed rows equals '
      'counting every touched page again, and every row drawn on its own '
      'equals the row drawn with its pages', () async {
    final seeds = seedsFrom('KEPT_STORE_SEEDS', 12);
    for (var seed = 1; seed <= seeds; seed++) {
      await store_model.runSeed(seed, 120);
    }
    stdout.writeln(
      '${keptChecks.summaries} kept summaries and ${keptChecks.rows} rows '
      'drawn on their own were checked',
    );
    expect(seeds, greaterThan(0));
    expect(keptChecks.summaries, greaterThan(seeds * 100));
    expect(keptChecks.rows, greaterThan(seeds * 300));
  }, tags: 'stress');

  test('over the take model, every summary kept by changed rows equals '
      'counting every touched page again', () async {
    final seeds = seedsFrom('KEPT_TAKE_SEEDS', 30);
    for (var seed = 1; seed <= seeds; seed++) {
      await take_model.runSeed(seed, 80);
    }
    stdout.writeln(
      '${keptChecks.summaries} kept summaries and ${keptChecks.rows} rows '
      'drawn on their own were checked',
    );
    expect(seeds, greaterThan(0));
    expect(keptChecks.summaries, greaterThan(seeds * 100));
    expect(keptChecks.rows, greaterThan(seeds * 50));
  }, tags: 'stress');
}
