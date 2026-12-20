part of 'store.dart';

final class _PutText extends _Write {
  const _PutText(super.area, this.name, this.text);

  final String name;
  final String text;
}

int _unreadableIn(StrategySummary summary) => switch (summary.readability) {
  AllReadable() => 0,
  SomeUnreadable(:final damaged, :final newer) => damaged + newer,
};

extension _DraftStore on LibraryStore {
  Future<Stored<void>> _findDrafts() async {
    switch (await _lease.areas(draftAreaPrefix)) {
      case StorageFailed(:final failure):
        return StorageFailed(failure);
      case Done(:final value):
        for (final area in value) {
          if (draftAreaNamed(area) case DraftArea(:final digest)) {
            _drafted.add(digest);
          }
        }
        return done;
    }
  }

  void _forgetDraft(String digest) {
    _drafted.remove(digest);
    _drafts.remove(digest);
    _draftSummaries.remove(digest);
  }

  Future<DraftCopied> _makeDraft(String strategyPublicId) async {
    if (_settle() case StorageFailed(:final failure)) return NotSaved(failure);
    final digest = digestOf(strategyPublicId);
    final LoadedStrategy strategy;
    switch (await _strategy(strategyPublicId)) {
      case Found(:final value):
        strategy = value;
      case NotFound():
        return Refused(NoSuchStrategy(strategyPublicId));
      case NotRead(:final failure):
        return NotSaved(failure);
      case InUnreadableStrategy(:final listing):
        return Refused(StrategyNotReadable(listing.ref));
    }
    if (strategy.keeping == Keeping.cloud) {
      return Refused(KeptInTheCloud(strategyPublicId));
    }
    if (strategy.header case HeaderPlaced(row: final UnreadableStrategy row)) {
      return Refused(UnreadableRowInTheWay(row));
    }
    if (_writtenElsewhere(strategy, strategyPublicId) case final refusal?) {
      return Refused(refusal);
    }
    if (_drafted.contains(digest)) return const NothingToSave();
    final List<StoredEntry> rows;
    switch (await _lease.entries(strategy.area, '')) {
      case StorageFailed(:final failure):
        return NotSaved(failure);
      case Done(:final value):
        rows = value;
    }
    final draft = DraftArea(digest).name;
    return _commit(
      [for (final (:key, :value) in rows) _PutText(draft, key, value)],
      () {
        _drafted.add(digest);
        if (_summaries[digest] case final summary?) {
          _draftSummaries[digest] = summary;
        }
        return rows.length;
      },
    );
  }

  Future<_Rebuilt> _draftSummaryFor(LoadedStrategy draft) async {
    if (_draftSummaries[draft.digest] case final summary?) {
      return _RebuiltSummary(summary);
    }
    final ReadableStrategy header;
    switch (draft.header) {
      case HeaderPlaced(row: final ReadableStrategy row):
        header = row;
      case HeaderPlaced(row: final UnreadableStrategy row):
        return _HeaderUnreadable(row);
      case HeaderUnplaced() || HeaderAbsent():
        return _HeaderMissing(StrategyRef(draft.area));
    }
    if (await _loadPages(draft, draft.pageDigests) case StorageFailed(
      :final failure,
    )) {
      return _RebuildNotRead(failure);
    }
    final summary = LibraryStore._summaryOf(draft, header, const {});
    _draftSummaries[draft.digest] = summary;
    return _RebuiltSummary(summary);
  }

  Future<LibraryEditResult> _saveDraft(String strategyPublicId) async {
    if (_settle() case StorageFailed(:final failure)) return NotSaved(failure);
    final digest = digestOf(strategyPublicId);
    final LoadedStrategy saved;
    switch (await _strategy(strategyPublicId)) {
      case Found(:final value):
        saved = value;
      case NotFound():
        return Refused(NoSuchStrategy(strategyPublicId));
      case NotRead(:final failure):
        return NotSaved(failure);
      case InUnreadableStrategy(:final listing):
        return Refused(StrategyNotReadable(listing.ref));
    }
    if (saved.keeping == Keeping.cloud) {
      return Refused(KeptInTheCloud(strategyPublicId));
    }
    final LoadedStrategy draft;
    switch (await _strategy(strategyPublicId, draft: true)) {
      case Found(:final value):
        draft = value;
      case NotFound() || InUnreadableStrategy():
        return Refused(NoDraft(strategyPublicId));
      case NotRead(:final failure):
        return NotSaved(failure);
    }
    final StrategySummary summary;
    switch (await _draftSummaryFor(draft)) {
      case _RebuiltSummary(summary: final found):
        summary = found;
      case _HeaderUnreadable(:final row):
        return Refused(UnreadableRowInTheWay(row));
      case _HeaderMissing(:final ref):
        return Refused(StrategyNotReadable(ref));
      case _RebuildRefused(:final refusal):
        return Refused(refusal);
      case _RebuildNotRead(:final failure):
        return NotSaved(failure);
      case _NoStrategyThere():
        return Refused(NoDraft(strategyPublicId));
    }
    if (_unreadableIn(summary) > 0) {
      switch (await _rebuilt(digest)) {
        case _RebuiltSummary(summary: final stored):
          if (_unreadableIn(summary) > _unreadableIn(stored)) {
            return Refused(DraftDamaged(strategyPublicId));
          }
        case _RebuildNotRead(:final failure):
          return NotSaved(failure);
        case _HeaderUnreadable() ||
            _HeaderMissing() ||
            _RebuildRefused() ||
            _NoStrategyThere():
          return Refused(StrategyNotReadable(StrategyRef(saved.area)));
      }
    }
    final Map<String, String> kept;
    final List<StoredEntry> drafted;
    switch ((
      await _lease.entries(saved.area, ''),
      await _lease.entries(draft.area, ''),
    )) {
      case (StorageFailed(:final failure), _) ||
          (_, StorageFailed(:final failure)):
        return NotSaved(failure);
      case (Done(value: final stored), Done(:final value)):
        kept = {for (final (:key, :value) in stored) key: value};
        drafted = value;
    }
    final changes = <_Write>[];
    for (final (:key, :value) in drafted) {
      if (kept.remove(key) != value) {
        changes.add(_PutText(saved.area, key, value));
      }
    }
    for (final name in kept.keys) {
      changes.add(_DeleteName(saved.area, name));
    }
    if (changes.isEmpty &&
        summary == _summaries[digest] &&
        !_unsaved.contains(digest)) {
      return const NothingToSave();
    }
    changes.add(_PutSummary(digest, summary));
    final result = await _commit<LibraryEdited, LibraryRefusal>(changes, () {
      _strategies.remove(digest);
      _summaries[digest] = summary;
      _unsaved.remove(digest);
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
  }

  Future<DraftCopied> _discardDraft(String strategyPublicId) async {
    if (_settle() case StorageFailed(:final failure)) return NotSaved(failure);
    final digest = digestOf(strategyPublicId);
    if (!_drafted.contains(digest)) return const NothingToSave();
    final area = DraftArea(digest).name;
    final int rows;
    switch (await _lease.keys(area, '')) {
      case StorageFailed(:final failure):
        return NotSaved(failure);
      case Done(:final value):
        rows = value.length;
    }
    return _commit([_ClearArea(area)], () {
      _forgetDraft(digest);
      return rows;
    });
  }

  Future<Stored<DraftStanding>> _draftStanding(String strategyPublicId) async {
    if (_settle() case StorageFailed(:final failure)) {
      return StorageFailed(failure);
    }
    final digest = digestOf(strategyPublicId);
    if (!_drafted.contains(digest)) return const Done(DraftStanding.none);
    switch ((
      await _lease.entries(StrategyArea(digest).name, ''),
      await _lease.entries(DraftArea(digest).name, ''),
    )) {
      case (StorageFailed(:final failure), _) ||
          (_, StorageFailed(:final failure)):
        return StorageFailed(failure);
      case (Done(value: final stored), Done(value: final drafted)):
        final kept = {for (final (:key, :value) in stored) key: value};
        final same =
            kept.length == drafted.length &&
            drafted.every((entry) => kept[entry.key] == entry.value);
        return Done(same ? DraftStanding.same : DraftStanding.differs);
    }
  }

  Future<Stored<ReadableStrategy?>> _draftHeader(
    String strategyPublicId,
  ) async {
    final digest = digestOf(strategyPublicId);
    final StrategyHeader header;
    if (_drafts[digest] case final loaded?) {
      header = loaded.header;
    } else {
      switch (await _lease.read(
        DraftArea(digest).name,
        const HeaderName().name,
      )) {
        case KeyNotRead(:final failure):
          return StorageFailed(failure);
        case KeyMissing():
          return const Done(null);
        case KeyHeld(:final value):
          header = headerFrom(
            StrategyRow.parse(
              admit(value),
              spot: _named(digest, known: strategyPublicId),
            ),
          );
      }
    }
    return Done(switch (header) {
      HeaderPlaced(row: final ReadableStrategy row)
          when row.publicId == strategyPublicId =>
        row,
      _ => null,
    });
  }

  Future<Stored<List<ReadableStrategy>>> _draftsFollowing(
    _LibraryEdit edit,
  ) async {
    final followed = <ReadableStrategy>[];
    for (final MapEntry(key: id, value: after) in edit._headers.entries) {
      final digest = digestOf(id);
      final before = edit._stored[id]?.$1;
      if (before == null || !_drafted.contains(digest)) continue;
      final renamed = before.name != after.name;
      final moved = before.folderPublicId != after.folderPublicId;
      if (!renamed && !moved) continue;
      final ReadableStrategy draft;
      switch (await _draftHeader(id)) {
        case StorageFailed(:final failure):
          return StorageFailed(failure);
        case Done(value: null):
          continue;
        case Done(:final value?):
          draft = value;
      }
      final changed = draft.rewritten(
        name: renamed ? after.name : null,
        folder: switch (after.folderPublicId) {
          _ when !moved => const KeepValue(),
          final folder? => SetValue(folder),
          null => const ClearValue(),
        },
        revision: draft.revision + 1,
      );
      edit.writes.add(_PutRow(DraftArea(digest).name, changed));
      followed.add(changed);
    }
    return Done(followed);
  }

  void _draftsFollowed(_LibraryEdit edit, List<ReadableStrategy> followed) {
    for (final write in edit.writes) {
      if (write case _ClearArea(:final area)) {
        if (draftAreaNamed(area) case DraftArea(:final digest)) {
          _forgetDraft(digest);
        }
      }
    }
    for (final header in followed) {
      final digest = digestOf(header.publicId);
      _drafts[digest]?.header = HeaderPlaced(header);
      if (_draftSummaries[digest] case final summary?) {
        _draftSummaries[digest] = summary.withHeader(header);
      }
    }
  }
}

extension DraftVersions on LibraryStore {
  Future<Stored<StrategyWritten?>> draftWrittenOf(String strategyPublicId) =>
      _inTurn(() async {
        if (_settle() case StorageFailed(:final failure)) {
          return StorageFailed(failure);
        }
        return switch (await _strategy(strategyPublicId, draft: true)) {
          Found(:final value) => Done(value.written),
          NotRead(:final failure) => StorageFailed(failure),
          NotFound() || InUnreadableStrategy() => const Done(null),
        };
      });
}
