import 'dart:convert';
import 'dart:io';

import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/sqlite_storage.dart';
import 'package:icarus_library/src/cloud/codec.dart'
    show attemptToJson, entryToJson, factsToJson, landedToJson;
import 'package:icarus_library/src/cloud/op_facts.dart' show revisionOfRow;
import 'package:sqlite3/sqlite3.dart' show sqlite3;

const _usage = '''
dart run tool/store_read_check.dart keys <library.sqlite>
dart run tool/store_read_check.dart read <library.sqlite>
dart run tool/store_read_check.dart land <library.sqlite>

keys prints every stored key and value. read opens the store and prints what
it reads: each strategy, its pages and settings, every page's drawn and stored
items, and a cloud strategy's owner, facts, entries, attempts, landed work and
shown results with their debts. land opens a session on every cloud strategy
and delivers each one a page result holding the rows already stored for a
page the queue does not change, then prints what it delivered.
''';

bool _any(Object payload) => true;

Future<void> main(List<String> arguments) async {
  if (arguments case [final command, final path]) {
    final out = switch (command) {
      'keys' => _keys(path),
      'read' => await _opened(path, _read),
      'land' => await _opened(path, _land),
      _ => null,
    };
    if (out != null) {
      stdout.writeln(const JsonEncoder.withIndent(' ').convert(out));
      return;
    }
  }
  stderr.write(_usage);
  exitCode = 64;
}

Map<String, Object?> _keys(String path) {
  final database = sqlite3.open(path);
  try {
    return {
      'rows': [
        for (final row in database.select(
          'SELECT area, key, value FROM rows ORDER BY area, key',
        ))
          [row['area'], row['key'], row['value']],
      ],
      'generation': [
        for (final row in database.select('SELECT * FROM generation'))
          row.values,
      ],
    };
  } finally {
    database.close();
  }
}

Future<Object?> _opened(
  String path,
  Future<Object?> Function(LibraryStore store) use,
) async {
  final engine = SqliteEngine(path);
  final store = switch (await LibraryStore.open(
    engine,
    canRead: const CanRead(element: _any, lineupGroup: _any),
    clock: () => DateTime.utc(2026, 11, 28),
    build: 'store-read-check',
  )) {
    StoreOpened(:final store) => store,
    StoreNotOpened(:final problem) => throw StateError('$problem'),
  };
  try {
    return await use(store);
  } finally {
    await store.close();
    await engine.close();
  }
}

List<StrategySummary> _strategies(LibraryStore store) =>
    switch (store.library) {
      LibraryOpen(:final list) => list.strategies,
      LibraryShut(:final failure) => throw StateError('$failure'),
    };

T _found<T>(Reading<T> reading, String what) => switch (reading) {
  Found(:final value) => value,
  final other => throw StateError('$what could not be read: $other'),
};

String _version(Version? version) => '$version';

Map<String, Object?> _shownRow(ShownRow row) => {
  'page': row.page,
  'revision': row.revision,
  'life': row.life,
  'digest': row.digest,
};

Object? _debt(ReadState state) => switch (state) {
  ReadOwed(:final since) || ReadRefused(:final since) => '$state since $since',
  NotReadThisSession() || ReadThisSession() => '$state',
};

Map<String, Object?> _shown(Shown shown) => {
  'strategy': switch (shown.strategy) {
    final row? => _shownRow(row),
    null => null,
  },
  'pages': {
    for (final MapEntry(:key, :value) in shown.pages.entries)
      key: _shownRow(value),
  },
  'trashed': {
    for (final MapEntry(:key, :value) in shown.trashed.entries)
      key: _shownRow(value),
  },
  'settings': {
    for (final MapEntry(:key, :value) in shown.settings.entries)
      key: _shownRow(value),
  },
  'rows': {
    for (final MapEntry(:key, :value) in shown.rows.entries)
      '$key': _shownRow(value),
  },
  'highest': {
    for (final MapEntry(:key, :value) in shown.highest.entries)
      '$key': _version(value),
  },
  'content': {
    for (final MapEntry(:key, :value) in shown.content.entries)
      key: {
        for (final MapEntry(key: part, value: digest) in value.entries)
          '$part': digest,
      },
  },
  'list': _debt(shown.list),
  'pageReads': {
    for (final MapEntry(:key, :value) in shown.pageReads.entries)
      key: _debt(value),
  },
  'trash': '${shown.trashListed}',
};

Object? _sync(StrategySync sync) => switch (sync) {
  LocalStrategy() => 'local',
  CloudHeld(:final owner, :final rows) => {
    'held': '$owner',
    'rows': [for (final row in rows) '${row.ref.name}: ${row.problem}'],
  },
  CloudStrategy(:final owner, :final queue, :final role) => {
    'facts': factsToJson(owner, queue.strategy, role: role),
    'entries': [for (final entry in queue.entries) entryToJson(entry)],
    'attempts': [
      for (final attempt in queue.attempts.values) attemptToJson(attempt),
    ],
    'landed': [for (final work in queue.landed) landedToJson(work)],
    'nextAttempt': queue.nextAttempt,
    'nextSession': queue.nextSession,
    'shown': _shown(queue.shown),
  },
};

Map<String, Object?> _rows(Iterable<Row> rows) => {
  for (final row in rows) '${row.key}': row.toJson(),
};

Future<Object?> _read(LibraryStore store) async => {
  for (final summary in _strategies(store))
    summary.publicId: await () async {
      final content = _found(
        await store.readStrategy(summary.publicId),
        summary.publicId,
      );
      return {
        'strategy': content.strategy.toJson(),
        'pages': [for (final page in content.pages) page.toJson()],
        'settings': {
          for (final MapEntry(:key, :value) in content.settings.entries)
            key: value.toJson(),
        },
        'unplaced': [for (final row in content.unplaced) row.ref.name],
        'foreign': [for (final name in content.foreignNames) name.name],
        'content': {
          for (final page in content.pages)
            page.publicId: await () async {
              final drawn = _found(
                await store.readPage(summary.publicId, page.publicId),
                page.publicId,
              );
              final held = _found(
                await store.heldOnPage(summary.publicId, page.publicId),
                page.publicId,
              );
              return {
                'drawn': {
                  ..._rows(drawn.elements),
                  ..._rows(drawn.lineupGroups),
                },
                'stored': {
                  ..._rows(held.elements.values),
                  ..._rows(held.lineupGroups.values),
                },
              };
            }(),
        },
        'sync': _sync(content.sync),
      };
    }(),
};

Future<Object?> _land(LibraryStore store) async {
  final landed = <String, Object?>{};
  for (final summary in _strategies(store)) {
    final id = summary.publicId;
    final content = _found(await store.readStrategy(id), id);
    if (content.sync case CloudStrategy(:final owner)) {
      final opened = await store.record(owner, id, const [
        AppRestarted(build: 'store-read-check'),
        ConnectionReturned(Generation(client: 9001, connection: 1)),
      ]);
      if (opened is! Saved<Recorded, CommitRefusal>) {
        landed[id] = 'no session: $opened';
        continue;
      }
      final cloud = _found(await store.readStrategy(id), id).sync;
      if (cloud is! CloudStrategy) {
        landed[id] = 'no longer a readable cloud strategy: $cloud';
        continue;
      }
      final shown = cloud.queue.shown;
      final page = [
        for (final page in content.pages)
          if (shown.content.containsKey(page.publicId) &&
              shown.pages[page.publicId]?.revision == revisionOfRow(page))
            page,
      ].firstOrNull;
      if (page == null) {
        landed[id] = 'no page whose stored result the queue leaves alone';
        continue;
      }
      final held = _found(await store.heldOnPage(id, page.publicId), id);
      final result = await store.record(owner, id, [
        BaseArrived(
          PageRead(
            page: page,
            elements: [...held.elements.values],
            lineupGroups: [...held.lineupGroups.values],
          ),
          session: cloud.queue.session.number,
          point: const ResultPoint(
            client: 9001,
            connection: 1,
            snapshot: 1 << 40,
            serverTime: 1 << 50,
          ),
        ),
      ]);
      landed[id] = {
        'page': page.publicId,
        'items': held.elements.length + held.lineupGroups.length,
        'result': switch (result) {
          Saved(:final value) => [
            for (final outcome in value.outcomes) '${outcome.runtimeType}',
          ],
          final other => '$other',
        },
      };
    }
  }
  return landed;
}
