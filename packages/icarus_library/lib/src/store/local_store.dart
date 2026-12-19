part of 'store.dart';

const pageTrashRetention = Duration(days: 30);

typedef TrashPurged = Saving<int, Never>;

typedef _LocalStep = ({
  StrategyOp op,
  List<RowWrite> writes,
  List<Row> removed,
  Undo undo,
  Map<String, PageTally> recounted,
});

bool _pastRestoring(PageRow page, DateTime now) => switch (page) {
  ConfirmedTrashedPage(restorableUntil: final until?) => !now.isBefore(until),
  _ => false,
};

List<RowWrite> _trashedAt(List<RowWrite> writes, DateTime now) => [
  for (final write in writes)
    switch (write) {
      RowChanged(
        :final before,
        after: final PendingTrashedPage page,
        :final fields,
      ) =>
        RowChanged(
          before: before,
          after: ConfirmedTrashedPage(
            publicId: page.publicId,
            strategyPublicId: page.strategyPublicId,
            name: page.name,
            isAutoNamed: page.isAutoNamed,
            sortIndex: page.sortIndex,
            isAttack: page.isAttack,
            revision: page.revision,
            deletedAt: now,
            deletedBy: const DeletedByYou(),
            restorableUntil: now.add(pageTrashRetention),
            unknownFields: page.unknownFields,
          ),
          fields: fields,
        ),
      _ => write,
    },
];

extension _LocalStore on LibraryStore {
  Future<AnsweredBatch> _commitLocal(
    LoadedStrategy strategy,
    ReadableStrategy header,
    List<StrategyOp> asked,
  ) async {
    final strategyPublicId = header.publicId;
    final digest = strategy.digest;
    if (_writtenElsewhere(strategy, strategyPublicId) case final refusal?) {
      return Refused(refusal);
    }
    for (final op in asked) {
      if (await _loadPages(strategy, _pagesFor(op, strategy))
          case StorageFailed(:final failure)) {
        return NotSaved(failure);
      }
    }
    final StrategySummary before;
    switch (await (strategy.draft
        ? _draftSummaryFor(strategy)
        : _summaryFor(strategy))) {
      case _RebuiltSummary(summary: final found):
        before = found;
      case _HeaderUnreadable(:final row):
        return Refused(UnreadableRowInTheWay(row));
      case _HeaderMissing(:final ref):
        return Refused(StrategyNotReadable(ref));
      case _RebuildRefused(:final refusal):
        return Refused(refusal);
      case _RebuildNotRead(:final failure):
        return NotSaved(failure);
      case _NoStrategyThere():
        return Refused(NoSuchStrategy(strategyPublicId));
    }
    final pending = PendingRows(strategy, header);
    final applied = <_LocalStep>[];
    final alreadyStored = <String, ChangeAlreadyStored>{};
    final now = _storedPrecision(_clock());
    for (final op in asked) {
      if (LibraryStore._blocked(strategy, op) case final refusal?) {
        return Refused(refusal);
      }
      if (op case PageRestoreOp(:final pagePublicId)) {
        if (strategy.unplacedPages.firstOrNull case final row?) {
          return Refused(UnplacedRowInTheWay(row.ref));
        }
        if (pending.page(pagePublicId) case final page?
            when _pastRestoring(page, now)) {
          return Refused(
            OpRefusal(const Rejected(RejectionReason.notFound), opId: op.opId),
          );
        }
      }
      switch (applyOp(pending, op, keepsDeleted: false)) {
        case OpUnchanged():
          alreadyStored[op.opId] = ChangeAlreadyStored(
            op.opId,
            rowAt(pending, targetOf(op)),
          );
          continue;
        case OpRefused(:final refusal):
          return Refused(OpRefusal(refusal, opId: op.opId));
        case OpApplied(:final writes, :final removed, :final undo):
          final stamped = LibraryStore._stamped(
            pending.strategy,
            _trashedAt(writes, now),
            now,
          );
          pending
            ..drop(removed)
            ..take(stamped);
          applied.add((
            op: op,
            writes: stamped,
            removed: removed,
            undo: undo,
            recounted: {
              for (final page in {
                ...StrategySummary.pagesCounted(stamped),
                for (final row in removed)
                  switch (row) {
                    ElementRow(:final pagePublicId) ||
                    LineupGroupRow(:final pagePublicId) => pagePublicId,
                    _ => throw StateError('$row is not removed by an op'),
                  },
              })
                page: pending.tallyOn(page),
            },
          ));
      }
    }
    if (applied.isEmpty) return Saved([...alreadyStored.values]);
    final area = strategy.area;
    final changes = <_Write>[];
    final committed = <Committed>[];
    var summary = before;
    var (after, pagesAfter, settingsAfter) = strategy.after(header, const []);
    final pagesById = {for (final page in pagesAfter) page.publicId: page};
    final settingsById = {
      for (final row in settingsAfter) row.pagePublicId: row,
    };
    for (final step in applied) {
      for (final row in step.removed) {
        changes.add(_DeleteName(area, nameOf(row).name));
      }
      for (final write in step.writes) {
        if (LibraryStore._inTheWay(
              strategy.heldUnder(nameOf(write.after)),
              write.after,
            )
            case final refusal?) {
          return Refused(refusal);
        }
        changes.add(_PutRow(area, write.after));
        if (write case RowChanged(
          :final before,
        ) when nameOf(before).name != nameOf(write.after).name) {
          changes.add(_DeleteName(area, nameOf(before).name));
        }
        switch (write.after) {
          case final ReadableStrategy row:
            after = row;
          case final PageRow row:
            pagesById[row.publicId] = row;
          case final PageSettingsRow row:
            settingsById[row.pagePublicId] = row;
          case _:
            break;
        }
      }
      summary = summary.after(
        after,
        pagesById.values,
        settingsById.values,
        step.recounted,
      );
      committed.add(
        Committed(
          change: StrategyEdited(
            strategyPublicId: strategyPublicId,
            opId: step.op.opId,
            writes: step.writes,
            removed: [for (final row in step.removed) row.key],
            summary: summary,
          ),
          undo: step.undo,
        ),
      );
    }
    final summaryAfter = summary;
    if (!strategy.draft) changes.add(_PutSummary(digest, summaryAfter));
    final writtenAnswers = {
      for (final each in committed) each.change.opId: ChangeWritten(each),
    };
    final AnsweredBatch result = await _commit(changes, () {
      for (final step in applied) {
        strategy
          ..drop(step.removed)
          ..take(step.writes);
      }
      if (strategy.draft) {
        _draftSummaries[digest] = summaryAfter;
      } else {
        _summaries[digest] = summaryAfter;
        _unsaved.remove(digest);
      }
      return List<ChangeAnswer>.unmodifiable([
        for (final op in asked)
          ?(writtenAnswers[op.opId] ?? alreadyStored[op.opId]),
      ]);
    });
    if (result case Saved()) {
      for (final Committed(:change) in committed) {
        _emit(
          strategy.draft
              ? DraftEdited(
                  strategyPublicId: strategyPublicId,
                  opId: change.opId,
                  writes: change.writes,
                  removed: change.removed,
                )
              : change,
        );
      }
    }
    return result;
  }

  WrittenAtAnotherVersion? _writtenElsewhere(
    LoadedStrategy strategy,
    String strategyPublicId,
  ) => switch ((strategy.written, _writesAt)) {
    (WrittenAt(:final version), final int writes) when version == writes =>
      null,
    (WrittenNotRecorded(), null) => null,
    (final written, _) => WrittenAtAnotherVersion(strategyPublicId, written),
  };

  Future<TrashPurged> _purgeTrash() async {
    if (_settle() case StorageFailed(:final failure)) return NotSaved(failure);
    final kept = [
      for (final MapEntry(:key, :value) in _summaries.entries)
        if (value.sync is KeptHere) key,
    ];
    var purged = 0;
    for (final digest in kept) {
      switch (await _inTurn(() => _purgeTrashOf(digest))) {
        case Saved(:final value):
          purged += value;
        case NothingToSave() || Refused():
          break;
        case NotSaved(:final failure):
          return NotSaved(failure);
        case SaveInDoubt(:final failure):
          return SaveInDoubt(failure);
      }
    }
    return purged == 0 ? const NothingToSave() : Saved(purged);
  }

  Future<Stored<bool>> _holdsExpiredTrash(String digest, DateTime now) async {
    if (_strategies[digest] case final loaded?) {
      return Done(loaded.pages.any((page) => _pastRestoring(page, now)));
    }
    final area = StrategyArea(digest);
    final strategy = _named(digest, known: _summaries[digest]?.publicId);
    switch (await _lease.entries(area.name, 'page/')) {
      case StorageFailed(:final failure):
        return StorageFailed(failure);
      case Done(:final value):
        for (final (:key, :value) in value) {
          if (readName(area, key) case PageName(digest: final page)) {
            if (PageRow.parse(
                  admit(value),
                  spot: _named(page),
                  strategy: strategy,
                )
                case Placed(:final row) when _pastRestoring(row, now)) {
              return const Done(true);
            }
          }
        }
        return const Done(false);
    }
  }

  Future<TrashPurged> _purgeTrashOf(String digest) async {
    if (_settle() case StorageFailed(:final failure)) return NotSaved(failure);
    if (_summaries[digest]?.sync is! KeptHere) return const NothingToSave();
    final now = _clock();
    switch (await _holdsExpiredTrash(digest, now)) {
      case StorageFailed(:final failure):
        return NotSaved(failure);
      case Done(value: false):
        return const NothingToSave();
      case Done():
        break;
    }
    final wasLoaded = _strategies.containsKey(digest);
    final LoadedStrategy strategy;
    switch (await _strategyAt(digest)) {
      case Found(:final value):
        strategy = value;
      case NotRead(:final failure):
        return NotSaved(failure);
      case NotFound() || InUnreadableStrategy():
        return const NothingToSave();
    }
    try {
      final before = _summaries[digest];
      if (strategy.keeping != Keeping.here || before == null) {
        return const NothingToSave();
      }
      final ReadableStrategy header;
      switch (strategy.header) {
        case HeaderPlaced(row: final ReadableStrategy row):
          header = row;
        case HeaderPlaced() || HeaderUnplaced() || HeaderAbsent():
          return const NothingToSave();
      }
      final expired = {
        for (final page in strategy.pages)
          if (_pastRestoring(page, now)) digestOf(page.publicId): page.publicId,
      };
      final area = strategy.area;
      final changes = <_Write>[];
      for (final page in expired.keys) {
        switch (await _lease.keys(area, pageContentPrefix(page))) {
          case StorageFailed(:final failure):
            return NotSaved(failure);
          case Done(:final value):
            changes
              ..addAll([for (final name in value) _DeleteName(area, name)])
              ..add(_DeleteName(area, PageName(page).name))
              ..add(_DeleteName(area, SettingsName(page).name));
        }
      }
      final summary = before.after(
        header,
        [
          for (final page in strategy.pages)
            if (!expired.containsValue(page.publicId)) page,
        ],
        [
          for (final row in strategy.allSettings)
            if (!expired.containsValue(row.pagePublicId)) row,
        ],
        const {},
      );
      changes.add(_PutSummary(digest, summary));
      final result = await _commit<int, Never>(changes, () {
        expired.keys.forEach(strategy.forgetPage);
        _summaries[digest] = summary;
        _unsaved.remove(digest);
        return expired.length;
      });
      if (result case Saved() when summary != before) {
        _emit(
          LibraryEdited(
            summaries: [summary],
            removedStrategies: const [],
            removedUnreadableStrategies: const [],
            folders: const [],
            removedFolders: const [],
          ),
        );
      }
      return result;
    } finally {
      if (!wasLoaded) _strategies.remove(digest);
    }
  }
}

extension LocalCommits on LibraryStore {
  Future<AnsweredBatch> commitEach(
    String strategyPublicId,
    List<StrategyOp> ops, {
    bool draft = false,
  }) => _commitAll(null, strategyPublicId, ops, draft: draft);
}
