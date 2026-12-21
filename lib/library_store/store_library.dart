import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/domain/folder.dart';
import 'package:icarus/library_rows/folder_as_row.dart';
import 'package:icarus/library_rows/strategy_as_rows.dart';
import 'package:icarus/library_store/hive_naming.dart';
import 'package:icarus/library_store/library_migration.dart';
import 'package:icarus/library_store/store_pictures.dart' as store_pictures;
import 'package:icarus/library_store/stored_strategy.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/strategy/library_records.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/strategy_migrator.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus_library/icarus_library.dart';

final class StoreRecords<T> implements LibraryRecords<T> {
  StoreRecords([Map<String, T> items = const {}])
      : _items = SplayTreeMap.of(items, compareHiveKeys);

  final SplayTreeMap<String, T> _items;
  final _changed = StreamController<String>.broadcast();

  void _put(String id, T value) {
    _items[id] = value;
    _changed.add(id);
  }

  void _remove(String id) {
    if (_items.remove(id) != null) _changed.add(id);
  }

  void _replaceAll(Map<String, T> items) {
    final touched = {..._items.keys, ...items.keys};
    _items
      ..clear()
      ..addAll(items);
    touched.forEach(_changed.add);
  }

  @override
  T? get(String id) => _items[id];

  List<String> get ids => [..._items.keys];

  @override
  bool containsKey(String id) => _items.containsKey(id);

  @override
  Iterable<T> get values => _items.values;

  @override
  int get length => _items.length;

  @override
  bool get isNotEmpty => _items.isNotEmpty;

  @override
  Listenable listenable({List<String?>? keys}) =>
      _Changes(_changed.stream, keys?.toSet());

  @override
  Stream<String> changes() => _changed.stream;
}

final class _Changes implements Listenable {
  _Changes(this._changed, this._keys);

  final Stream<String> _changed;
  final Set<String?>? _keys;
  final _listening = <VoidCallback, StreamSubscription<String>>{};

  @override
  void addListener(VoidCallback listener) {
    _listening[listener]?.cancel();
    _listening[listener] = _changed.listen((id) {
      if (_keys == null || _keys.contains(id)) listener();
    });
  }

  @override
  void removeListener(VoidCallback listener) =>
      _listening.remove(listener)?.cancel();
}

final class StoreWriteFailed implements Exception {
  const StoreWriteFailed(this.words);

  final String words;

  @override
  String toString() => words;
}

sealed class StoreLibraryLoad {
  const StoreLibraryLoad();
}

final class StoreLibraryLoaded extends StoreLibraryLoad {
  const StoreLibraryLoaded(this.library);

  final StoreLibrary library;
}

final class StoreLibraryNotLoaded extends StoreLibraryLoad {
  const StoreLibraryNotLoaded(this.why);

  final String why;
}

typedef _Held = ({
  Map<String, StrategySummary> summaries,
  Map<String, Folder> folders,
});

typedef _Whole = ({
  StrategyData strategy,
  StrategySummary summary,
  _RowIds? rowIds,
  _Trash trashed,
});

final class _Trash {
  const _Trash(
    this.pages,
    this.settings,
    this.listed,
    this.elementIds,
    this.groupIds,
    this.pictures,
  );

  factory _Trash.of(StrategyRowSet rows, StrategySummary listed) {
    final pages = [...rows.pages.whereType<TrashedPage>()];
    if (pages.isEmpty) return none;
    final ids = {for (final page in pages) page.publicId};
    return _Trash(
      pages,
      [
        for (final row in rows.settings)
          if (ids.contains(row.pagePublicId)) row,
      ],
      listed,
      {
        for (final row in rows.elements)
          if (ids.contains(row.pagePublicId)) row.publicId,
      },
      {
        for (final row in rows.lineupGroups)
          if (ids.contains(row.pagePublicId)) row.publicId,
      },
      _picturesOn(rows, ids),
    );
  }

  static Set<String>? _picturesOn(StrategyRowSet rows, Set<String> pageIds) {
    final pictures = <String>{};
    for (final page in pageIds) {
      final onPage = store_pictures.picturesOfRows(
        page,
        rows.elementsOn(page),
        rows.lineupGroupsOn(page),
      );
      if (onPage == null) return null;
      pictures.addAll(onPage);
    }
    return pictures;
  }

  static const none = _Trash([], [], null, {}, {}, {});

  final List<PageRow> pages;
  final List<PageSettingsRow> settings;
  final StrategySummary? listed;
  final Set<String> elementIds;
  final Set<String> groupIds;
  final Set<String>? pictures;

  StrategyRowSet without(StrategyRowSet rows) {
    if (pages.isEmpty) return rows;
    final trashed = {for (final page in pages) page.publicId};
    bool kept(String pageId) => !trashed.contains(pageId);
    return StrategyRowSet(
      strategy: rows.strategy,
      pages: rows.pages.where((page) => kept(page.publicId)),
      settings: rows.settings.where((row) => kept(row.pagePublicId)),
      elements: rows.elements.where((row) => kept(row.pagePublicId)),
      lineupGroups: rows.lineupGroups.where((row) => kept(row.pagePublicId)),
    );
  }

  StrategySummary listedWith(StrategySummary summary, StrategyRowSet rows) =>
      switch (listed) {
        null => summary,
        final listed => summary.after(
            rows.strategy,
            [...rows.pages, ...pages],
            [...rows.settings, ...settings],
            {
              for (final page in pages)
                if (listed.tallies[page.publicId] case final tally?)
                  page.publicId: tally,
            },
          ),
      };
}

final class _RowIds {
  _RowIds._(this.numbers, this._elementsOn, this._groupsOn);

  factory _RowIds.of(StrategyRowSet rows) {
    final elementsOn = {
      for (final page in rows.pages) page.publicId: <String>{}
    };
    final groupsOn = {for (final page in rows.pages) page.publicId: <String>{}};
    for (final row in rows.elements) {
      (elementsOn[row.pagePublicId] ??= {}).add(row.publicId);
    }
    for (final row in rows.lineupGroups) {
      (groupsOn[row.pagePublicId] ??= {}).add(row.publicId);
    }
    return _RowIds._(_numbersOf(rows.elements), elementsOn, groupsOn);
  }

  final Map<String, int> numbers;
  final Map<String, Set<String>> _elementsOn;
  final Map<String, Set<String>> _groupsOn;

  static Map<String, int> _numbersOf(Iterable<ElementRow> elements) => {
        for (final element in elements)
          if (element
              case ReadableElementRow(:final publicId, :final sortIndex))
            publicId: sortIndex,
      };

  Set<String> get pages => {..._elementsOn.keys};

  Set<String> elementsOff(Set<String> pages) => {
        for (final MapEntry(:key, :value) in _elementsOn.entries)
          if (!pages.contains(key)) ...value,
      };

  Set<String> groupsOff(Set<String> pages) => {
        for (final MapEntry(:key, :value) in _groupsOn.entries)
          if (!pages.contains(key)) ...value,
      };

  _RowIds after(
    StrategyRowSet written, {
    required Set<String> content,
    required Set<String> removed,
  }) {
    final rewritten = {...content, ...removed};
    Map<String, Set<String>> pagesAfter<R>(
      Map<String, Set<String>> before,
      Iterable<R> rows,
      String Function(R row) pageOf,
      String Function(R row) idOf,
    ) {
      final after = {
        for (final MapEntry(:key, :value) in before.entries)
          if (!rewritten.contains(key)) key: value,
        for (final page in content) page: <String>{},
      };
      for (final row in rows) {
        after[pageOf(row)]!.add(idOf(row));
      }
      return after;
    }

    final gone = {
      for (final page in rewritten) ...?_elementsOn[page],
    };
    return _RowIds._(
      {
        for (final MapEntry(:key, :value) in numbers.entries)
          if (!gone.contains(key)) key: value,
        ..._numbersOf(written.elements),
      },
      pagesAfter(
        _elementsOn,
        written.elements,
        (row) => row.pagePublicId,
        (row) => row.publicId,
      ),
      pagesAfter(
        _groupsOn,
        written.lineupGroups,
        (row) => row.pagePublicId,
        (row) => row.publicId,
      ),
    );
  }
}

typedef _Changed = ({Set<String> content, Set<String> removed});

_Changed? _changedBetween(StrategyData held, StrategyData asked, _RowIds ids) {
  if (held.versionNumber != asked.versionNumber) return null;
  final before = {for (final page in held.pages) page.id: page};
  final after = {for (final page in asked.pages) page.id};
  if (after.length != asked.pages.length) return null;
  if (!ids.pages.containsAll(before.keys)) return null;
  return (
    content: {
      for (final page in asked.pages)
        if (before[page.id]?.sameContentAs(page) != true) page.id,
    },
    removed: ids.pages.difference(after),
  );
}

sealed class _Read {
  const _Read();
}

final class _ReadWhole extends _Read {
  const _ReadWhole(this.held);

  final _Held held;
}

final class _ReadNot extends _Read {
  const _ReadNot(this.why);

  final String why;
}

Future<_Read> _readLibrary(LibraryStore store) async {
  final LibraryList list;
  switch (store.library) {
    case LibraryOpen(list: final open):
      list = open;
    case LibraryShut(:final failure):
      return _ReadNot('the store is shut: $failure');
  }
  if (list.unplaced case [final first, ...]) {
    return _ReadNot('a row could not be placed: ${first.ref}');
  }
  final folders = <String, Folder>{};
  for (final row in list.folders) {
    switch (row) {
      case final ReadableFolder readable:
        switch (folderFromRow(readable)) {
          case FolderMade(:final folder):
            folders[folder.id] = folder;
          case FolderRefused(:final problems):
            return _ReadNot(
              'the folder ${row.publicId} cannot be read: $problems',
            );
        }
      case UnreadableFolder():
        return _ReadNot('the folder ${row.publicId} cannot be read');
    }
  }
  if (list.unreadableStrategies case [final first, ...]) {
    return _ReadNot('a strategy cannot be read: ${first.ref}');
  }
  final kept = [
    for (final summary in list.strategies)
      if (summary.sync is KeptHere) summary,
  ];
  final Map<String, StrategyWritten> written;
  switch (await store.writtenOf([for (final summary in kept) summary.publicId])) {
    case Done(:final value):
      written = value;
    case StorageFailed(:final failure):
      return _ReadNot('the versions the strategies were written at: $failure');
  }
  final summaries = <String, StrategySummary>{};
  for (final summary in kept) {
    final id = summary.publicId;
    if (_versionRefusal(summary, written[id]) case final refusal?) {
      return _ReadNot(refusal);
    }
    if (mapNamed(summary.mapData) == null) {
      return _ReadNot(
        'the strategy "${summary.name}" ($id) is on a map this build does '
        'not know: ${summary.mapData}',
      );
    }
    summaries[id] = summary;
  }
  return _ReadWhole((summaries: summaries, folders: folders));
}

String? _versionRefusal(StrategySummary summary, StrategyWritten? written) =>
    switch (written) {
      WrittenAt(:final version) when version <= Settings.versionNumber => null,
      WrittenAt(:final version) =>
        'the strategy "${summary.name}" (${summary.publicId}) was written by '
            'a newer version of Icarus ($version)',
      WrittenNotRecorded() || null =>
        'the strategy "${summary.name}" (${summary.publicId}) has no record '
            'of the version of Icarus that wrote it: the store was written by '
            'a build from before that record was kept',
      WrittenUnreadable(:final stored) =>
        'the strategy "${summary.name}" (${summary.publicId}) has a version '
            'record this build cannot read: $stored',
    };

sealed class _WholeRead {
  const _WholeRead();
}

final class _WholeMade extends _WholeRead {
  const _WholeMade(this.whole);

  final _Whole whole;
}

final class _WholeNot extends _WholeRead {
  const _WholeNot(this.why);

  final String why;
}

Future<_WholeRead> _readWhole(
  LibraryStore store,
  StrategySummary listed,
) async {
  final id = listed.publicId;
  final StrategyRowSet rows;
  final int version;
  switch (await readStoredRows(store, id)) {
    case StoredRowsRead(rows: final read, :final written):
      if (_versionRefusal(listed, written) case final refusal?) {
        return _WholeNot(refusal);
      }
      rows = read;
      version = (written as WrittenAt).version;
    case StoredRowsNot(:final stored):
      return _WholeNot('the strategy $id reads as $stored');
  }
  switch (strategyOfRows(rows, versionNumber: version)) {
    case StoredAsData(:final strategy):
      final current = StrategyMigrator.migrateToCurrentVersion(strategy);
      final summary = summaryOfRows(rows);
      final trashed = _Trash.of(rows, summary);
      return _WholeMade((
        strategy: current,
        summary: summary,
        rowIds: identical(current, strategy)
            ? _RowIds.of(trashed.without(rows))
            : null,
        trashed: trashed,
      ));
    case final other:
      return _WholeNot('the strategy $id reads as $other');
  }
}

sealed class _Commit {
  const _Commit();
}

final class _Committed extends _Commit {
  const _Committed();
}

final class _NotCommitted extends _Commit {
  const _NotCommitted(this.words, {this.mayHaveLanded = false});

  final String words;
  final bool mayHaveLanded;
}

_Commit _removalOf(LibraryEditResult result) => switch (result) {
      Refused(reason: NoSuchStrategy()) => const _Committed(),
      _ => _commitOf(result),
    };

_Commit _commitOf(LibraryEditResult result) => switch (result) {
      Saved() || NothingToSave() => const _Committed(),
      Refused(:final reason) =>
        _NotCommitted('the library refused the change: $reason'),
      NotSaved(:final failure) =>
        _NotCommitted('the change was not saved: $failure'),
      SaveInDoubt(:final failure) => _NotCommitted(
          'the change may not have been saved: $failure',
          mayHaveLanded: true,
        ),
    };

final class _InFlight {
  _InFlight(this.replay);

  final void Function() replay;
}

String _unwritable(StrategyData strategy, List<RowsProblem> problems) =>
    'the strategy ${strategy.id} cannot be written: '
    '${problems.map(rowsProblemWords).join('; ')}';

Folder _copyOf(Folder folder) => Folder(
      name: folder.name,
      id: folder.id,
      dateCreated: folder.dateCreated,
      iconId: folder.iconId,
      color: folder.color,
      parentID: folder.parentID,
      customColor: folder.customColor,
    );

LibraryWrite _failed(String words, {bool mayHaveLanded = false}) =>
    LibraryWriteFailed(
      StoreWriteFailed(words),
      StackTrace.current,
      mayHaveLanded: mayHaveLanded,
    );

final class StoreLibrary {
  StoreLibrary._(this._store, this._lost, _Held held)
      : summaries = StoreRecords(held.summaries),
        folders = StoreRecords(held.folders) {
    _store.changes.listen(_editedInStore);
  }

  LibraryStore get store => _store;

  String? _onOps;

  void editedThroughOps(String? id) {
    _onOps = id;
    if (id != null) strategies._remove(id);
  }

  void _editedInStore(StoreChange change) {
    if (change case StrategyEdited(:final strategyPublicId, :final summary)
        when summaries.containsKey(strategyPublicId)) {
      strategies._remove(strategyPublicId);
      _rowIds.remove(strategyPublicId);
      _trashed.remove(strategyPublicId);
      summaries._put(strategyPublicId, summary);
    }
  }

  Future<BatchResult> commitFromOutsideAnEditor(
    String id,
    List<StrategyOp> ops, {
    required bool draft,
  }) async {
    final result = await _store.commitAll(id, ops, draft: draft);
    if (result case Saved(:final value) when !draft) {
      for (final committed in value) {
        _editedInStore(committed.change);
      }
    }
    return result;
  }

  static Future<StoreLibraryLoad> load(
    LibraryStore store, {
    required void Function(String why) lost,
    Iterable<String> holding = const [],
  }) async {
    switch (await _readLibrary(store)) {
      case _ReadWhole(:final held):
        final library = StoreLibrary._(store, lost, held);
        for (final id in holding) {
          final listed = held.summaries[id];
          if (listed != null && await library.readStrategy(id) == null) {
            return StoreLibraryNotLoaded(
              'the strategy "${listed.name}" ($id) was being worked on and '
              'could not be read again',
            );
          }
        }
        return StoreLibraryLoaded(library);
      case _ReadNot(:final why):
        return StoreLibraryNotLoaded(why);
    }
  }

  final LibraryStore _store;
  final void Function(String why) _lost;
  var _isLost = false;
  var _readsAgain = 0;
  var _rowIds = <String, _RowIds>{};
  var _trashed = <String, _Trash>{};
  final _reading = <String, Future<StrategyData?>>{};
  final _headerChanges = <String, List<void Function(StrategyData)>>{};
  final strategies = StoreRecords<StrategyData>();
  final StoreRecords<StrategySummary> summaries;
  final StoreRecords<Folder> folders;
  Future<void> _turn = Future.value();
  final _inFlight = <_InFlight>[];

  Future<LibraryWrite> _write({
    required void Function() show,
    required void Function() replay,
    required Future<_Commit> Function() commit,
  }) {
    show();
    final inFlight = _InFlight(replay);
    _inFlight.add(inFlight);
    final written = Completer<LibraryWrite>();
    _turn = _turn.then((_) async {
      final committed = await commit();
      _inFlight.remove(inFlight);
      switch (committed) {
        case _Committed():
          written.complete(const LibraryWritten());
        case _NotCommitted(:final words, :final mayHaveLanded):
          if (mayHaveLanded) {
            AppErrorReporter.reportError(
              'The library store lost the answer to a save, which may have '
              'landed: $words',
              source: 'libraryStore.lostAnswer',
              promptUser: false,
            );
          }
          await _readAgain();
          written.complete(_failed(words, mayHaveLanded: mayHaveLanded));
      }
    });
    return written.future;
  }

  Future<SummariesWrittenBack> writeBackRebuiltSummaries({
    required bool Function() stillServed,
  }) {
    final written = Completer<SummariesWrittenBack>();
    _turn = _turn.then((_) async {
      if (_isLost || !stillServed()) {
        written.complete(const NothingToSave());
        return;
      }
      final result = await _store.writeBackRebuiltSummaries();
      switch (result) {
        case Saved() || NothingToSave():
          break;
        case NotSaved(:final failure):
          AppErrorReporter.reportError(
            'The library store did not write back the summaries it rebuilt at '
            'open; the next open rebuilds them again: $failure',
            source: 'libraryStore.summariesWrittenBack',
            promptUser: false,
          );
          _lostIfShut();
        case SaveInDoubt(:final failure):
          AppErrorReporter.reportError(
            'The library store lost the answer to writing back the summaries '
            'it rebuilt at open: $failure',
            source: 'libraryStore.lostAnswer',
            promptUser: false,
          );
          _lostIfShut();
        case Refused():
          break;
      }
      written.complete(result);
    });
    return written.future;
  }

  Future<void> purgeExpiredTrash({
    required bool Function() stillServed,
  }) async {
    if (_isLost || !stillServed()) return;
    switch (await _store.purgeExpiredTrash()) {
      case Saved() || NothingToSave() || Refused():
        break;
      case NotSaved(:final failure) || SaveInDoubt(:final failure):
        AppErrorReporter.reportError(
          'The library store did not remove the pages whose time in the trash '
          'is up; the next open tries again: $failure',
          source: 'libraryStore.trashPurged',
          promptUser: false,
        );
        _lostIfShut();
    }
  }

  void _becomeLost(String why) {
    if (_isLost) return;
    _isLost = true;
    _lost(why);
  }

  void _lostIfShut() {
    if (_store.library case LibraryShut(:final failure)) {
      _becomeLost('the store is shut: $failure');
    }
  }

  Future<void> _readAgain() async {
    final read = await _readLibrary(_store);
    final again = <String, _Whole>{};
    if (read case _ReadWhole(:final held)) {
      for (final id in strategies.ids) {
        if (held.summaries[id] case final listed?) {
          switch (await _readWhole(_store, listed)) {
            case _WholeMade(:final whole):
              again[id] = whole;
            case _WholeNot(:final why):
              _reportNotRead(why);
          }
        }
      }
    }
    _readsAgain++;
    switch (read) {
      case _ReadWhole(:final held):
        strategies._replaceAll({
          for (final MapEntry(:key, :value) in again.entries)
            key: value.strategy,
        });
        summaries._replaceAll({
          ...held.summaries,
          for (final MapEntry(:key, :value) in again.entries)
            key: value.summary,
        });
        folders._replaceAll(held.folders);
        _rowIds = {
          for (final MapEntry(:key, :value) in again.entries)
            if (value.rowIds case final rowIds?) key: rowIds,
        };
        _trashed = {
          for (final MapEntry(:key, :value) in again.entries)
            key: value.trashed,
        };
        for (final inFlight in [..._inFlight]) {
          inFlight.replay();
        }
      case _ReadNot(:final why):
        _becomeLost(why);
    }
  }

  void _reportNotRead(String why) => AppErrorReporter.reportError(
        'A strategy in the library could not be read: $why',
        source: 'libraryStore.strategyNotRead',
        promptUser: false,
      );

  String? _folderRefusal(String? folderId) =>
      folderId == null || folders.containsKey(folderId)
          ? null
          : 'the folder $folderId is not in the library';

  String? _heldRefusal<T>(StoreRecords<T> records, String id, T stored) =>
      identical(records.get(id), stored)
          ? null
          : 'the library no longer holds this $id as it was handed in';

  Future<LibraryWrite> putStrategy(StrategyData strategy) async {
    if (_folderRefusal(strategy.folderID) case final refusal?) {
      return _failed(refusal);
    }
    final held = strategies.get(strategy.id);
    final before = summaries.get(strategy.id);
    final ids = _rowIds[strategy.id];
    final changed = held == null || before == null || ids == null
        ? null
        : _changedBetween(held, strategy, ids);
    if (before == null || ids == null || changed == null) {
      return _putAll(strategy);
    }
    final rewritten = {...changed.content, ...changed.removed};
    final trashed = _trashed[strategy.id] ?? _Trash.none;
    final StrategyRowSet rows;
    switch (pagesToRows(
      strategy,
      content: changed.content,
      elementIdsElsewhere: {
        ...ids.elementsOff(rewritten),
        ...trashed.elementIds,
      },
      groupIdsElsewhere: {...ids.groupsOff(rewritten), ...trashed.groupIds},
      storedNumbers: ids.numbers,
    )) {
      case PagesRowsRefused(:final problems):
        return _failed(_unwritable(strategy, problems));
      case PagesRowsMade(rows: final made):
        rows = made;
    }
    final summary = before.afterPages(
      rows,
      content: changed.content,
      pages: [...rows.pages, ...trashed.pages],
      settings: [...rows.settings, ...trashed.settings],
    );
    final rowIds = ids.after(
      rows,
      content: changed.content,
      removed: changed.removed,
    );
    final readsAgain = _readsAgain;
    return _write(
      show: () {
        strategies._put(strategy.id, strategy);
        summaries._put(strategy.id, summary);
        _rowIds[strategy.id] = rowIds;
      },
      replay: () {
        strategies._put(strategy.id, strategy);
        summaries._put(strategy.id, summary);
        _rowIds.remove(strategy.id);
      },
      commit: () async {
        if (_readsAgain != readsAgain) return _putWhole(strategy);
        final result = await _store.putPages(
          rows,
          content: changed.content,
          removed: changed.removed,
          writtenAt: strategy.versionNumber,
        );
        if (result case Refused(reason: PutNeedsWholeStrategy())) {
          return _putWhole(strategy);
        }
        return _commitOf(result);
      },
    );
  }

  Future<LibraryWrite> _putAll(StrategyData strategy) async {
    final trashed = _trashed[strategy.id] ?? _Trash.none;
    final StrategyRowSet rows;
    switch (strategyToRows(
      strategy,
      storedNumbers: _rowIds[strategy.id]?.numbers ?? const {},
      elementIdsInTrash: trashed.elementIds,
      groupIdsInTrash: trashed.groupIds,
    )) {
      case StrategyRowsRefused(:final problems):
        return _failed(_unwritable(strategy, problems));
      case StrategyRowsMade(rows: final made):
        rows = made;
    }
    final summary = trashed.listedWith(summaryOfRows(rows), rows);
    final rowIds = _RowIds.of(rows);
    void show() {
      strategies._put(strategy.id, strategy);
      summaries._put(strategy.id, summary);
      _rowIds[strategy.id] = rowIds;
    }

    return _write(
      show: show,
      replay: show,
      commit: () => _putRows(rows, writtenAt: strategy.versionNumber),
    );
  }

  Future<_Commit> _putWhole(StrategyData strategy) {
    final numbers = _rowIds.remove(strategy.id)?.numbers ?? const {};
    final trashed = _trashed[strategy.id] ?? _Trash.none;
    return switch (strategyToRows(
      strategy,
      storedNumbers: numbers,
      elementIdsInTrash: trashed.elementIds,
      groupIdsInTrash: trashed.groupIds,
    )) {
      StrategyRowsRefused(:final problems) =>
        Future.value(_NotCommitted(_unwritable(strategy, problems))),
      StrategyRowsMade(:final rows) =>
        _putRows(rows, writtenAt: strategy.versionNumber),
    };
  }

  Future<Set<String>?> picturesKeptAside(String id) {
    final trashed = (_trashed[id] ?? _Trash.none).pictures;
    if (trashed == null || !_store.hasDraft(id)) {
      return SynchronousFuture(trashed);
    }
    return store_pictures.picturesInDraft(_store, id).then(
          (drafted) => drafted == null ? null : {...trashed, ...drafted},
        );
  }

  Future<StrategyData?> readStrategy(String id) {
    if (id == _onOps) return _holdFromStore(id);
    if (strategies.get(id) case final held?) return SynchronousFuture(held);
    if (!summaries.containsKey(id)) return SynchronousFuture(null);
    return _reading[id] ??= _holdFromStore(id);
  }

  Future<StrategyData?> _holdFromStore(String id) {
    final read = Completer<StrategyData?>();
    _turn = _turn.then((_) async {
      StrategyData? held;
      try {
        held = await _heldNow(id);
      } on Object catch (error, stackTrace) {
        AppErrorReporter.reportError(
          'Reading the strategy $id from the library threw.',
          source: 'libraryStore.strategyNotRead',
          error: error,
          stackTrace: stackTrace,
          promptUser: false,
        );
      }
      _reading.remove(id);
      read.complete(held);
    });
    return read.future;
  }

  Future<StrategyData?> _heldNow(String id) async {
    if (id == _onOps) strategies._remove(id);
    if (strategies.get(id) case final held?) return held;
    final asked = summaries.get(id);
    if (asked == null || _isLost) return null;
    final _Whole whole;
    switch (await _readWhole(_store, asked)) {
      case _WholeMade(whole: final made):
        whole = made;
      case _WholeNot(:final why):
        _reportNotRead(why);
        return null;
    }
    if (!summaries.containsKey(id)) return null;
    final strategy = whole.strategy;
    for (final apply in [...?_headerChanges[id]]) {
      apply(strategy);
    }
    if (id != _onOps) strategies._put(id, strategy);
    summaries._put(
      id,
      whole.summary.filed(
        name: strategy.name,
        folderPublicId: strategy.folderID,
      ),
    );
    if (whole.rowIds case final rowIds?) _rowIds[id] = rowIds;
    _trashed[id] = whole.trashed;
    return strategy;
  }

  Future<LibraryWrite> renameStrategy(String id, String name) => _changeHeader(
        id,
        RenameStrategy(id, name),
        (strategy) => strategy.name = name,
        (summary) =>
            summary.filed(name: name, folderPublicId: summary.folderPublicId),
      );

  Future<LibraryWrite> moveStrategy(String id, String? folderId) {
    if (_folderRefusal(folderId) case final refusal?) {
      return Future.value(_failed(refusal));
    }
    return _changeHeader(
      id,
      MoveStrategy(id, folderId),
      (strategy) => strategy.folderID = folderId,
      (summary) => summary.filed(name: summary.name, folderPublicId: folderId),
    );
  }

  Future<LibraryWrite> _changeHeader(
    String id,
    LibraryChange change,
    void Function(StrategyData strategy) apply,
    StrategySummary Function(StrategySummary summary) file,
  ) async {
    if (!summaries.containsKey(id)) {
      return _failed('the library does not hold the strategy $id');
    }
    void show() {
      if (strategies.get(id) case final held?) {
        apply(held);
        strategies._put(id, held);
      }
      if (summaries.get(id) case final summary?) {
        summaries._put(id, file(summary));
      }
    }

    final asked = _headerChanges.putIfAbsent(id, () => [])..add(apply);
    return _write(
      show: show,
      replay: show,
      commit: () async {
        final committed = _commitOf(await _store.editLibrary([change]));
        asked.remove(apply);
        return committed;
      },
    );
  }

  Future<_Commit> _putRows(
    StrategyRowSet rows, {
    required int writtenAt,
  }) async =>
      _commitOf(await _store.putStrategy(rows, writtenAt: writtenAt));

  Future<LibraryWrite> putFolder(Folder folder) async {
    if (folderPlaceRefused(folder, folder.parentID, folders)
        case final refused?) {
      return refused;
    }
    return _writeFolder(folder);
  }

  Future<LibraryWrite> restyleFolder(Folder stored, void Function() change) {
    if (_heldRefusal(folders, stored.id, stored) case final refusal?) {
      return Future.value(_failed(refusal));
    }
    change();
    return _writeFolder(stored);
  }

  Future<LibraryWrite> moveFolder(Folder stored, String? parentId) {
    if (_heldRefusal(folders, stored.id, stored) case final refusal?) {
      return Future.value(_failed(refusal));
    }
    if (folderPlaceRefused(stored, parentId, folders) case final refused?) {
      return Future.value(refused);
    }
    stored.parentID = parentId;
    return _writeFolder(stored);
  }

  Future<LibraryWrite> _writeFolder(Folder folder) {
    final row = PutFolder(_folderRow(folder));
    final asWritten = _copyOf(folder);
    return _write(
      show: () => folders._put(folder.id, folder),
      replay: () => folders._put(folder.id, asWritten),
      commit: () async => _commitOf(await _store.editLibrary([row])),
    );
  }

  Future<LibraryWrite> deleteStrategy(String id) {
    void show() {
      strategies._remove(id);
      summaries._remove(id);
      _rowIds.remove(id);
      _trashed.remove(id);
    }

    Future<_Commit> remove() async => switch (_store.library) {
          LibraryShut(:final failure) =>
            _NotCommitted('the store is shut: $failure'),
          LibraryOpen() =>
            _removalOf(await _store.editLibrary([RemoveStrategy(id)])),
        };
    return _write(
      show: show,
      replay: show,
      commit: remove,
    );
  }

  Future<LibraryWrite> deleteFoldersWithStrategies({
    required List<String> folderIds,
    required List<String> strategyIds,
  }) {
    if (_deleteRefusal(folderIds, strategyIds) case final refusal?) {
      return Future.value(_failed(refusal));
    }
    void show() {
      strategyIds.forEach(strategies._remove);
      strategyIds.forEach(summaries._remove);
      strategyIds.forEach(_rowIds.remove);
      strategyIds.forEach(_trashed.remove);
      folderIds.forEach(folders._remove);
    }

    return _write(
      show: show,
      replay: show,
      commit: () async {
        final LibraryList list;
        switch (_store.library) {
          case LibraryOpen(list: final open):
            list = open;
          case LibraryShut(:final failure):
            return _NotCommitted('the store is shut: $failure');
        }
        final going = {...folderIds};
        final inThem = {
          for (final summary in list.strategies)
            if (summary.sync is KeptHere &&
                going.contains(summary.folderPublicId))
              summary.publicId,
        };
        final asked = {
          for (final id in strategyIds)
            if (_store.summaryOf(id) != null) id,
        };
        if (!setEquals(inThem, asked)) {
          return const _NotCommitted(
            'the folders hold other strategies than the ones asked to go',
          );
        }
        final rows = [
          for (final row in list.folders)
            if (going.contains(row.publicId)) row,
        ];
        final removing = {...strategyIds};
        while (true) {
          final result = await _store.editLibrary([
            for (final id in removing) RemoveStrategy(id),
            for (final row in folderRowsChildrenFirst(rows))
              RemoveFolder(row.publicId),
          ]);
          if (result
              case Refused(reason: NoSuchStrategy(:final strategyPublicId))
              when removing.remove(strategyPublicId)) {
            continue;
          }
          return _commitOf(result);
        }
      },
    );
  }

  String? _deleteRefusal(List<String> folderIds, List<String> strategyIds) {
    final going = {...folderIds};
    final inThem = {
      for (final summary in summaries.values)
        if (going.contains(summary.folderPublicId)) summary.publicId,
    };
    final asked = {
      for (final id in strategyIds)
        if (summaries.containsKey(id)) id,
    };
    if (!setEquals(inThem, asked)) {
      return 'the folders hold other strategies than the ones asked to go';
    }
    for (final folder in folders.values) {
      if (going.contains(folder.parentID) && !going.contains(folder.id)) {
        return 'the folder ${folder.parentID} holds a folder not asked to go';
      }
    }
    return null;
  }

  ReadableFolder _folderRow(Folder folder) {
    final row = folderToRow(folder);
    return switch (_store.folderOf(folder.id)) {
      ReadableFolder(:final unknownFields) when unknownFields.isNotEmpty =>
        ReadableFolder(
          publicId: row.publicId,
          name: row.name,
          parentFolderPublicId: row.parentFolderPublicId,
          iconId: row.iconId,
          color: row.color,
          customColorValue: row.customColorValue,
          createdAt: row.createdAt,
          unknownFields: unknownFields,
        ),
      _ => row,
    };
  }
}
