part of 'store.dart';

typedef _Part = ({
  Set<String> listed,
  Set<String> content,
  Set<String> removed,
});

extension _PutStore on LibraryStore {
  Future<LibraryEditResult> _putPart(
    StrategyRowSet rows,
    Set<String> content,
    Set<String> removed,
    int? writtenAt,
  ) {
    final listed = {for (final page in rows.pages) page.publicId};
    if (!listed.containsAll(content) ||
        listed.intersection(removed).isNotEmpty) {
      throw ArgumentError.value(
        (content: content, removed: removed),
        'content',
        'every page with content is listed, and no removed page is',
      );
    }
    return _put(
      rows,
      writtenAt: writtenAt,
      part: (
        listed: {for (final id in listed) digestOf(id)},
        content: {for (final id in content) digestOf(id)},
        removed: {for (final id in removed) digestOf(id)},
      ),
    );
  }

  Future<LibraryEditResult> _put(
    StrategyRowSet rows, {
    required int? writtenAt,
    required _Part? part,
  }) => _inTurn(() async {
    if (_settle() case StorageFailed(:final failure)) {
      return NotSaved(failure);
    }
    if (_rowOutside(rows, content: part?.content) case final key?) {
      return Refused(RowOutsideStrategy(key));
    }
    if (rows.strategy.folderPublicId case final folder?) {
      if (_filingRefusal(folder, _folders) case final refusal?) {
        return Refused(refusal);
      }
    }
    final id = rows.strategy.publicId;
    final digest = digestOf(id);
    final area = strategyArea(id);
    final LoadedStrategy? loaded;
    switch (await _strategyAt(digest)) {
      case NotFound() when part != null:
        return Refused(NoSuchStrategy(id));
      case NotFound():
        loaded = null;
      case NotRead(:final failure):
        return NotSaved(failure);
      case InUnreadableStrategy(:final listing):
        return Refused(StrategyNotReadable(listing.ref));
      case Found(value: final strategy):
        switch (strategy.header) {
          case HeaderPlaced(row: final ReadableStrategy row)
              when row.publicId == id:
            break;
          case HeaderPlaced(row: final UnreadableStrategy row):
            return Refused(UnreadableRowInTheWay(row));
          case HeaderPlaced() || HeaderUnplaced() || HeaderAbsent():
            return Refused(StrategyNotReadable(StrategyRef(area)));
        }
        if (strategy.keeping == Keeping.cloud) {
          return Refused(KeptInTheCloud(id));
        }
        final named = {
          for (final page in rows.pages) digestOf(page.publicId),
          ...?part?.removed,
        };
        for (final digest in strategy.trashed) {
          if (named.contains(digest)) {
            return Refused(
              PutWouldDrop(
                StoredRowRef(area, PageName(digest).name),
                Dropped.trashedPage,
              ),
            );
          }
        }
        if (part != null) {
          if (_outsidePart(strategy, rows, part) case final key?) {
            return Refused(PutNeedsWholeStrategy(key));
          }
        }
        final read = switch (part) {
          null => strategy.pageDigests,
          _ => {...part.content.where(strategy.hasPageRow), ...part.removed},
        };
        if (await _loadPages(strategy, read) case StorageFailed(
          :final failure,
        )) {
          return NotSaved(failure);
        }
        if (_dropped(strategy, only: part == null ? null : read)
            case final refusal?) {
          return Refused(refusal);
        }
        loaded = strategy;
    }
    final keptTrash = switch (part) {
      null => loaded?.trashed ?? const <String>{},
      _ => const <String>{},
    };
    if (loaded != null && keptTrash.isNotEmpty) {
      for (final row in [...rows.elements, ...rows.lineupGroups]) {
        final pages = switch (row) {
          ElementRow(:final publicId) => loaded.pagesOfElement(publicId),
          LineupGroupRow(:final publicId) => loaded.pagesOfLineupGroup(
            publicId,
          ),
          _ => const <String>[],
        };
        if (pages.any(keptTrash.contains)) {
          return Refused(
            PutWouldDrop(
              StoredRowRef(area, nameOf(row).name),
              Dropped.rowOfTrashedPage,
            ),
          );
        }
      }
    }
    final rewritten = switch (loaded) {
      final loaded? when keptTrash.isNotEmpty => loaded.pageDigests.difference(
        keptTrash,
      ),
      _ => null,
    };
    final held = switch (part) {
      null => loaded?.heldRowsOn(rewritten, rewritten) ?? const {},
      _ => loaded!.heldRowsOn(
        {...part.listed, ...part.removed},
        {...part.content, ...part.removed},
      ),
    };
    final changes = <_Write>[];
    final written = <RowWrite>[];
    final kept = <RowKey>{};
    for (final row in rows.rows) {
      kept.add(row.key);
      switch (held[row.key]) {
        case (_, final stored)
            when sameJsonTree(stored.toJsonView(), row.toJsonView()):
          continue;
        case (final name, final stored) when !_keepsUnknownFields(stored, row):
          return Refused(
            PutWouldDrop(StoredRowRef(area, name), Dropped.unknownField),
          );
        case (final name, final stored):
          changes.add(_PutRow(area, row));
          if (nameOf(row).name != name) {
            changes.add(_DeleteName(area, name));
          }
          written.add(RowChanged(before: stored, after: row, fields: const {}));
        case null:
          changes.add(_PutRow(area, row));
          written.add(RowAdded(row));
      }
    }
    final gone = <Row>[];
    for (final MapEntry(key: key, value: (name, row)) in held.entries) {
      if (kept.contains(key)) continue;
      changes.add(_DeleteName(area, name));
      gone.add(row);
    }
    final writing = switch ((writtenAt, loaded?.written)) {
      (final version?, WrittenAt(version: final held)) when held == version =>
        null,
      (final version?, _) => version,
      (null, _) => null,
    };
    if (writing != null) changes.add(_PutWritten(area, writing));
    final StrategySummary summary;
    if (loaded == null || part == null) {
      bool kept(String pagePublicId) =>
          keptTrash.contains(digestOf(pagePublicId));
      summary = switch (loaded) {
        final loaded? when keptTrash.isNotEmpty => summaryOfRows(rows).after(
          rows.strategy,
          [...rows.pages, ...loaded.pages.where((page) => kept(page.publicId))],
          [
            ...rows.settings,
            ...loaded.allSettings.where((row) => kept(row.pagePublicId)),
          ],
          {
            for (final page in loaded.pages)
              if (kept(page.publicId))
                page.publicId: loaded
                    .loadedPage(digestOf(page.publicId))!
                    .tally(),
          },
        ),
        _ => summaryOfRows(rows),
      };
    } else {
      bool stays(String pagePublicId) =>
          !part.removed.contains(digestOf(pagePublicId)) &&
          rows.page(pagePublicId) == null;
      switch (await _summaryFor(loaded)) {
        case _RebuiltSummary(summary: final before):
          summary = before.afterPages(
            rows,
            content: {
              for (final page in rows.pages)
                if (part.content.contains(digestOf(page.publicId)))
                  page.publicId,
            },
            pages: [
              for (final page in loaded.pages)
                if (stays(page.publicId)) page,
              ...rows.pages,
            ],
            settings: [
              for (final row in loaded.allSettings)
                if (stays(row.pagePublicId)) row,
              ...rows.settings,
            ],
          );
        case _HeaderUnreadable(:final row):
          return Refused(UnreadableRowInTheWay(row));
        case _HeaderMissing(:final ref):
          return Refused(StrategyNotReadable(ref));
        case _RebuildRefused(:final refusal):
          return Refused(refusal);
        case _RebuildNotRead(:final failure):
          return NotSaved(failure);
        case _NoStrategyThere():
          return Refused(NoSuchStrategy(id));
      }
    }
    if (changes.isEmpty &&
        summary == _summaries[digest] &&
        !_unsaved.contains(digest)) {
      return const NothingToSave();
    }
    changes.add(_PutSummary(digest, summary));
    final result = await _commit<LibraryEdited, LibraryRefusal>(changes, () {
      if (loaded == null) {
        _strategies[digest] = LoadedStrategy.image(digest, rows)
          ..written = switch (writing) {
            final version? => WrittenAt(version),
            null => const WrittenNotRecorded(),
          };
      } else {
        if (writing != null) loaded.written = WrittenAt(writing);
        for (final write in written) {
          if (write case RowAdded(after: PageRow(:final publicId))) {
            loaded.addLoadedPage(digestOf(publicId), LoadedPage());
          }
        }
        loaded
          ..drop(gone)
          ..take(written);
      }
      _summaries[digest] = summary;
      _unsaved.remove(digest);
      _unreadable.remove(digest);
      return LibraryEdited(
        summaries: [summary],
        removedStrategies: const [],
        removedUnreadableStrategies: const [],
        folders: const [],
        removedFolders: const [],
      );
    });
    if (result case Saved(:final value)) _emit(value);
    return result;
  });
}

RowKey? _rowOutside(StrategyRowSet rows, {Set<String>? content}) {
  final id = rows.strategy.publicId;
  final pages = {for (final page in rows.pages) page.publicId};
  bool holds(String pagePublicId) =>
      pages.contains(pagePublicId) &&
      (content?.contains(digestOf(pagePublicId)) ?? true);
  for (final page in rows.pages) {
    if (page.strategyPublicId != id) return page.key;
  }
  for (final row in rows.settings) {
    if (!pages.contains(row.pagePublicId)) return row.key;
  }
  for (final row in rows.elements) {
    if (!holds(row.pagePublicId)) return row.key;
  }
  for (final row in rows.lineupGroups) {
    if (row.strategyPublicId != id || !holds(row.pagePublicId)) {
      return row.key;
    }
  }
  return null;
}

Set<String> _keys(JsonObject? fields) => {...?fields?.toMap().keys};

bool _keeps(JsonObject? stored, JsonObject? given) =>
    _keys(given).containsAll(_keys(stored));

bool _keepsUnknownFields(Row stored, Row given) => switch ((stored, given)) {
  (final ReadableStrategy a, final ReadableStrategy b) =>
    _keeps(a.unknownFields, b.unknownFields) &&
        _keeps(
          a.themeOverridePalette?.unknownFields,
          b.themeOverridePalette?.unknownFields,
        ),
  (final ReadablePageRow a, final ReadablePageRow b) => _keeps(
    a.unknownFields,
    b.unknownFields,
  ),
  (final ReadablePageSettings a, final ReadablePageSettings b) =>
    _keeps(a.unknownFields, b.unknownFields) &&
        _keeps(a.settings?.unknownFields, b.settings?.unknownFields),
  (final ReadableElementRow a, final ReadableElementRow b) =>
    _keeps(a.unknownFields, b.unknownFields) &&
        _keeps(a.payload.unknownFields, b.payload.unknownFields),
  (final ReadableLineupGroupRow a, final ReadableLineupGroupRow b) =>
    _keeps(a.unknownFields, b.unknownFields) &&
        _keeps(a.payload.unknownFields, b.payload.unknownFields),
  _ => true,
};

RowKey? _outsidePart(LoadedStrategy strategy, StrategyRowSet rows, _Part part) {
  for (final page in rows.pages) {
    final digest = digestOf(page.publicId);
    if (part.removed.contains(digest)) return page.key;
    if (!strategy.hasPageRow(digest) && !part.content.contains(digest)) {
      return page.key;
    }
  }
  final written = {...part.content, ...part.removed};
  for (final row in rows.elements) {
    if (!written.containsAll(strategy.pagesOfElement(row.publicId))) {
      return row.key;
    }
  }
  for (final row in rows.lineupGroups) {
    if (!written.containsAll(strategy.pagesOfLineupGroup(row.publicId))) {
      return row.key;
    }
  }
  return null;
}

LibraryRefusal? _dropped(LoadedStrategy strategy, {Set<String>? only}) {
  final area = strategy.area;
  StoredRowRef at(Row row) => StoredRowRef(area, nameOf(row).name);
  for (final name in strategy.foreignNames) {
    return PutWouldDrop(StoredRowRef(area, name.name), Dropped.foreignName);
  }
  for (final row in strategy.allUnplaced) {
    return UnplacedRowInTheWay(row.ref);
  }
  for (final page in strategy.pages) {
    switch (page) {
      case UnreadablePage():
        return UnreadableRowInTheWay(page);
      case TrashedPage() || LivePage():
        break;
    }
  }
  for (final row in strategy.allSettings) {
    if (row is UnreadablePageSettings) return UnreadableRowInTheWay(row);
  }
  final seen = <RowKey>{};
  for (final digest in only ?? strategy.pageDigests) {
    final page = strategy.loadedPage(digest)!;
    for (final row in [...page.elements.values, ...page.lineupGroups.values]) {
      if (!seen.add(row.key)) {
        return PutWouldDrop(at(row), Dropped.duplicateRow);
      }
    }
    for (final name in page.foreignNames) {
      return PutWouldDrop(StoredRowRef(area, name.name), Dropped.foreignName);
    }
    for (final row in page.unknownKinds) {
      return PutWouldDrop(StoredRowRef(area, row.key), Dropped.unknownKind);
    }
    for (final row in page.unplaced.values) {
      return UnplacedRowInTheWay(row.ref);
    }
    for (final row in [...page.elements.values, ...page.lineupGroups.values]) {
      switch (row) {
        case UnreadableElement() || UnreadableLineupGroup():
          return UnreadableRowInTheWay(row);
        case DeletedElement() || DeletedLineupGroup():
          return PutWouldDrop(at(row), Dropped.tombstone);
        case _:
          break;
      }
    }
  }
  return null;
}

StrategySummary summaryOfRows(StrategyRowSet rows) {
  final elements = <String, List<ElementRow>>{};
  for (final row in rows.elements) {
    (elements[row.pagePublicId] ??= []).add(row);
  }
  final groups = <String, List<LineupGroupRow>>{};
  for (final row in rows.lineupGroups) {
    (groups[row.pagePublicId] ??= []).add(row);
  }
  final tallies = {
    for (final page in {...elements.keys, ...groups.keys})
      page: PageTally.count(
        elements: elements[page] ?? const [],
        lineupGroups: groups[page] ?? const [],
      ),
  };
  return StrategySummary.of(
    strategy: rows.strategy,
    pages: rows.pages,
    settings: rows.settings,
    tallies: tallies,
    elsewhere: PageTally.empty,
  );
}
