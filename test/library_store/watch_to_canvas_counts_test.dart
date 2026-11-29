import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/store_editor_snapshot.dart';
import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/take_cost.dart';

Future<({int read, int converted})> _oneMove(
  Bench bench,
  StoreRowsConverted rows,
) async {
  await bench.take(bench.server.moved());
  final strategy = switch (await bench.store.readStrategy(takeStrategyId)) {
    Found(:final value) => value,
    final other => throw StateError('$other'),
  };
  final page = switch (await bench.store.readPage(takeStrategyId, takePageId)) {
    Found(:final value) => value,
    final other => throw StateError('$other'),
  };
  final before = rows.converted;
  final shell = storeShellOf(strategy, takeAccount)!;
  storePageOf(page, shell, rows)!;
  return (read: page.elements.length, converted: rows.converted - before);
}

void main() {
  for (final items in [300, 3000]) {
    test(
        'a teammate\'s move on a page of $items items reaches the canvas '
        'converting the rows the store changed, not the page', () async {
      final folder = await Directory.systemTemp.createTemp('watch-canvas-');
      addTearDown(() => folder.delete(recursive: true));
      final bench = await Bench.open(folder, items, 'watch-$items');
      addTearDown(bench.close);
      final rows = StoreRowsConverted();
      final first = await _oneMove(bench, rows);
      final counts = [
        for (var move = 0; move < 5; move++) await _oneMove(bench, rows)
      ];
      stdout.writeln('WATCH TO CANVAS $items items: first draw converted '
          '${first.converted} of ${first.read}; each later move converted '
          '${[for (final count in counts) count.converted]}');
      expect(first.converted, first.read);
      expect([for (final count in counts) count.converted], everyElement(1));
    }, timeout: const Timeout(Duration(minutes: 5)));
  }

  test(
      'a deleted row is drawn as the server sends it, deleted with its '
      'revision, and converted once however often the page is redrawn', () {
    final rows = StoreRowsConverted();
    final deleted = DeletedElement(
      publicId: 'gone',
      pagePublicId: takePageId,
      payload: ElementPayload(
        kind: ElementKind.agent,
        payloadVersion: 1,
        data: const {'id': 'gone'},
      ),
      sortIndex: 0,
      revision: 4,
    );
    final drawn = [
      for (var redraw = 0; redraw < 5; redraw++)
        rows.element(deleted, takeStrategyId),
    ];
    expect(drawn.first?.deleted, isTrue);
    expect(drawn.first?.revision, 4);
    expect(drawn.toSet(), hasLength(1));
    expect(rows.converted, 1);
  });
}
