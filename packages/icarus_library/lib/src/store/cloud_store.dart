part of 'store.dart';

final class _OnDisk {
  _OnDisk({
    required this.entries,
    required this.attempts,
    required this.owner,
    required this.facts,
    required this.landed,
    required this.groups,
    required this.shown,
    required this.role,
    required this.pictures,
  });

  final Map<int, QueueEntry> entries;
  final Map<int, AttemptFact> attempts;
  Account? owner;
  StrategyFacts? facts;
  StrategyRole role;
  final Map<String, StoredPictures?> pictures;
  final Map<(int, int), LandedWork> landed;
  final Map<ShownPiece, String> groups;
  final itemsIn = <ItemsPiece, Set<Target>>{};
  bool encodedThisRun = false;
  Shown shown;
}

final class _LoadedQueue {
  _LoadedQueue(this.disk, this.current, this.owner);

  final _OnDisk disk;
  CloudQueue current;
  final Account owner;
  _Tallies? tallies;
}

final class _Tallies {
  _Tallies(this.life, this.pages);

  final int? life;
  final List<PageRow> pages;
  final kept = <String, PageTallyIndex>{};
  final pageOf = <RowKey, String>{};

  bool drawsTheSameHeader(StrategyRowSet header) =>
      createdAtOf(header.strategy) == life &&
      const ListEquality<PageRow>().equals(header.pages.toList(), pages);

  void build(String page, StrategyRowSet drawn) {
    if (kept.remove(page) case final old?) {
      for (final key in old.keys) {
        if (pageOf[key] == page) pageOf.remove(key);
      }
    }
    final elements = drawn.elementsOn(page).toList();
    final groups = drawn.lineupGroupsOn(page).toList();
    storeWork.rowsTallied += elements.length;
    final index = PageTallyIndex(elements, groups);
    for (final key in index.keys) {
      if (pageOf[key] case final other? when other != page) {
        _leave(key, other);
      }
      pageOf[key] = page;
    }
    kept[page] = index;
  }

  void place(RowKey key, Row? row) {
    if (pageOf.remove(key) case final was?) _leave(key, was);
    final page = switch (row) {
      ElementRow(:final pagePublicId) ||
      LineupGroupRow(:final pagePublicId) => pagePublicId,
      _ => null,
    };
    final index = kept[page];
    if (page == null || index == null) return;
    storeWork.rowsTallied++;
    switch (row) {
      case final ElementRow element:
        index.setElement(key, element);
      case final LineupGroupRow group:
        index.setLineupGroup(key, group);
      case _:
        return;
    }
    pageOf[key] = page;
  }

  void _leave(RowKey key, String page) {
    switch (key) {
      case ElementKey():
        kept[page]?.setElement(key, null);
      case LineupGroupKey():
        kept[page]?.setLineupGroup(key, null);
      case _:
        break;
    }
  }
}

RowKey _keyOf(Target target, String strategyId) => switch (target) {
  ElementTarget(:final elementPublicId) => ElementKey(elementPublicId),
  LineupTarget(:final lineupPublicId) => LineupGroupKey(
    strategyId,
    lineupPublicId,
  ),
  _ => throw StateError('$target is not an item'),
};

String? _pageHolding(Row? row) => switch (row) {
  ElementRow(:final pagePublicId) ||
  LineupGroupRow(:final pagePublicId) ||
  PageSettingsRow(:final pagePublicId) => pagePublicId,
  PageRow(:final publicId) => publicId,
  _ => null,
};

Inapplicable? _keepRefusedOver(
  String opId,
  StrategyOp op,
  Row? base,
  Version? held,
) => switch ((op, base)) {
  (
    ElementPatchOp(merge: _?) || LineupGroupPatchOp(merge: _?),
    UnreadableElement() || UnreadableLineupGroup(),
  ) =>
    NotInThatState(opId, 'its row cannot be read to merge its fields over'),
  (
    ElementPatchOp(merge: _?) || LineupGroupPatchOp(merge: _?),
    null || DeletedElement() || DeletedLineupGroup(),
  ) ||
  (
    ElementPatchOp() ||
        ElementReorderOp() ||
        LineupGroupPatchOp() ||
        LineupGroupReorderOp(),
    DeletedElement() || DeletedLineupGroup(),
  ) => RowGone(opId, held: held),
  _ => null,
};

sealed class _KeepAnswer {
  const _KeepAnswer();
}

final class _KeepAsked extends _KeepAnswer {
  const _KeepAsked(this.kept);

  final UserKeptMine kept;
}

final class _KeepRefused extends _KeepAnswer {
  const _KeepRefused(this.why);

  final Inapplicable why;
}

Row? _drawnRowOf(StrategyRowSet rows, Target target) => switch (target) {
  ElementTarget(:final elementPublicId) => rows.element(elementPublicId),
  LineupTarget(:final lineupPublicId) => rows.lineupGroup(lineupPublicId),
  _ => null,
};

bool _copiesAPage(CloudQueue queue) => [
  for (final entry in queue.entries)
    if (entry is PendingOp) entry.op,
  for (final work in queue.landed) work.op,
].any((op) => op is PageAddOp && op.copyContentFromPagePublicId != null);

Set<Target> _queuedTargets(_OnDisk disk, CloudQueue next) {
  final entries = {for (final entry in next.entries) entry.place: entry};
  final landed = {
    for (final work in next.landed) (work.attempt, work.position): work,
  };
  return {
    for (final MapEntry(key: place, value: entry) in entries.entries)
      if (entry is PendingOp && disk.entries[place] != entry)
        targetOf(entry.op),
    for (final MapEntry(key: place, value: entry) in disk.entries.entries)
      if (entry is PendingOp && entries[place] != entry) targetOf(entry.op),
    for (final MapEntry(key: at, value: work) in landed.entries)
      if (disk.landed[at] != work) targetOf(work.op),
    for (final MapEntry(key: at, value: work) in disk.landed.entries)
      if (landed[at] != work) targetOf(work.op),
  };
}

bool _itemOp(StrategyOp op) =>
    op is ElementAddOp ||
    op is ElementPatchOp ||
    op is ElementDeleteOp ||
    op is ElementReorderOp;

final class _PutEntry extends _Write {
  const _PutEntry(super.area, this.entry);

  final QueueEntry entry;
}

final class _PutAttempt extends _Write {
  const _PutAttempt(super.area, this.attempt);

  final AttemptFact attempt;
}

final class _PutFacts extends _Write {
  const _PutFacts(
    super.area,
    this.owner,
    this.facts, {
    this.role = const RoleUnknown(),
  });

  final Account owner;
  final StrategyFacts facts;
  final StrategyRole role;
}

final class _PutPictures extends _Write {
  const _PutPictures(super.area, this.stored);

  final StoredPictures stored;
}

final class _Taken {
  StrategyRole? role;
  final pictures = <String, StoredPictures?>{};

  void pageLeft(String page) => pictures[digestOf(page)] = null;
}

final class _PutLanded extends _Write {
  const _PutLanded(super.area, this.work);

  final LandedWork work;
}

final class _PutGroup extends _Write {
  const _PutGroup(super.area, this.piece, this.text);

  final ShownPiece piece;
  final String text;
}

typedef _ResultTexts = ({
  Map<ShownPiece, String?> texts,
  Map<ItemsPiece, Set<Target>> members,
  bool whole,
});

final class _PutNumbers extends _Write {
  const _PutNumbers(this.numbers) : super(libraryArea);

  final Counters numbers;
}

sealed class _NumbersRow {
  const _NumbersRow();
}

final class _NoNumbersRow extends _NumbersRow {
  const _NoNumbersRow();
}

final class _NumbersRowRead extends _NumbersRow {
  const _NumbersRowRead(this.counters);

  final Counters counters;

  @override
  bool operator ==(Object other) =>
      other is _NumbersRowRead && other.counters == counters;

  @override
  int get hashCode => counters.hashCode;
}

final class _NumbersRowUnreadable extends _NumbersRow {
  const _NumbersRowUnreadable(this.problem);

  final String problem;
}

sealed class _QueueLoad {
  const _QueueLoad();
}

final class _QueueLoaded extends _QueueLoad {
  const _QueueLoaded(this.queue);

  final _LoadedQueue queue;
}

final class _QueueHeld extends _QueueLoad {
  const _QueueHeld(this.rows, this.owner);

  final List<UnreadableQueueRow> rows;
  final CloudOwner owner;
}

final class _QueueNotRead extends _QueueLoad {
  const _QueueNotRead(this.failure);

  final StorageFailure failure;
}

sealed class _CloudOpen {
  const _CloudOpen();
}

final class _CloudReady extends _CloudOpen {
  const _CloudReady(this.strategy, this.header, this.queue);

  final LoadedStrategy strategy;
  final ReadableStrategy header;
  final _LoadedQueue queue;
}

final class _CloudHeld extends _CloudOpen {
  const _CloudHeld(this.strategy, this.header, this.rows, this.owner);

  final LoadedStrategy strategy;
  final ReadableStrategy header;
  final List<UnreadableQueueRow> rows;
  final CloudOwner owner;
}

final class _CloudRefused extends _CloudOpen {
  const _CloudRefused(this.refusal);

  final CommitRefusal refusal;
}

final class _RowsDisagree implements Exception {
  const _RowsDisagree(this.refusal);

  final StoredRowsDisagree refusal;
}

final class _CloudUnread extends _CloudOpen {
  const _CloudUnread(this.failure);

  final StorageFailure failure;
}

RowKey? _outOfPlace(String strategyPublicId, ArrivedBase base) =>
    switch (base) {
      HeaderRead(:final strategy, :final pages, :final settings) => [
        if (strategy.publicId != strategyPublicId) strategy.key,
        for (final page in pages)
          if (page.strategyPublicId != strategyPublicId) page.key,
        for (final row in settings)
          if (!pages.any((page) => page.publicId == row.pagePublicId)) row.key,
      ].firstOrNull,
      PageRead(:final page, :final elements, :final lineupGroups) => [
        if (page.strategyPublicId != strategyPublicId) page.key,
        for (final row in elements)
          if (row.pagePublicId != page.publicId) row.key,
        for (final row in lineupGroups)
          if (row.pagePublicId != page.publicId ||
              row.strategyPublicId != strategyPublicId)
            row.key,
      ].firstOrNull,
      PageGone() || StrategyGone() => null,
    };

String? _trashOutOfPlace(String strategyPublicId, HeaderRead header) {
  for (final page in header.trash.entries) {
    if (page.strategyPublicId != strategyPublicId) {
      return 'page ${page.publicId} in the trash belongs to another strategy';
    }
    if (header.pages.any((live) => live.publicId == page.publicId)) {
      return 'page ${page.publicId} is in the trash and listed live';
    }
  }
  return null;
}

QueueEvent _trashInPlace(String strategyPublicId, QueueEvent event) {
  if (event case BaseArrived(
    base: final HeaderRead header,
    :final session,
    :final point,
  )) {
    if (_trashOutOfPlace(strategyPublicId, header) case final problem?) {
      return BaseArrived(
        HeaderRead(
          strategy: header.strategy,
          pages: header.pages,
          settings: header.settings,
          role: header.role,
          trash: TrashUnreadable(problem),
        ),
        session: session,
        point: point,
      );
    }
  }
  return event;
}

List<Row> _rowsOf(ArrivedBase base) => switch (base) {
  HeaderRead(:final strategy, :final pages, :final settings) => [
    strategy,
    ...pages,
    ...settings,
  ],
  PageRead(:final page, :final elements, :final lineupGroups) => [
    page,
    ...elements,
    ...lineupGroups,
  ],
  PageGone() || StrategyGone() => const [],
};

CopyStopped? _copyStop(StrategyRows rows, String source) {
  if (rows.page(source) is UnreadablePage) return CopySourceUnreadable(source);
  for (final element in rows.elementsOn(source)) {
    if (element case UnreadableElement(
      :final publicId,
      :final stored,
      :final reason,
      deleted: != true,
    )) {
      if (stored is! JsonObject) {
        return CopyHasNonObjectElement(source, publicId);
      }
      if (addableAsStored(element) == null) {
        return CopyHasUnsendableElement(source, publicId, reason);
      }
    }
  }
  for (final group in rows.lineupGroupsOn(source)) {
    if (group case UnreadableLineupGroup(:final publicId)) {
      return CopyHasUnreadableLineupGroup(source, publicId);
    }
  }
  return null;
}

CommitRefusal? _unfitResult(String strategyPublicId, List<QueueEvent> events) {
  for (final event in events) {
    if (event case BaseArrived(:final base)) {
      if (_outOfPlace(strategyPublicId, base) case final key?) {
        return ResultOutOfPlace(key);
      }
      for (final row in _rowsOf(base)) {
        if (createdAtOf(row) == null) return ResultWithoutLife(row.key);
      }
    }
  }
  return null;
}

final class _ItemDigests {
  _ItemDigests(this.strategy);

  final LoadedStrategy strategy;
  final _known = <String, String>{};

  void learnPage(String pageDigest) {
    if (strategy.loadedPage(pageDigest) case final loaded?) {
      for (final MapEntry(key: digest, value: row) in loaded.elements.entries) {
        _known[row.publicId] = digest;
      }
      for (final MapEntry(:key, :value) in loaded.lineupGroups.entries) {
        _known[value.publicId] = key;
      }
    }
  }

  String of(String id) => _known[id] ??= digestOf(id);

  StoreName nameOf(Row row, {String? onPage}) => switch (row) {
    ElementRow(:final pagePublicId, :final publicId) => ElementName(
      of(onPage ?? pagePublicId),
      of(publicId),
    ),
    LineupGroupRow(:final pagePublicId, :final publicId) => LineupName(
      of(onPage ?? pagePublicId),
      of(publicId),
    ),
    _ => nameOf(row),
  };
}

bool _comparedEqual(Row now, Row before) {
  storeWork.rowsCompared++;
  return now.runtimeType == before.runtimeType &&
      sameJsonTree(now.toJsonView(), before.toJsonView());
}

String _groupName(ShownPiece piece) => switch (piece) {
  ListPiece() => const HeaderReadName().name,
  PagePiece(:final page) => PageReadName(digestOf(page)).name,
  ItemsPiece(:final piece) => ItemsReadName(piece).name,
};

int _highest(Iterable<int> numbers) =>
    numbers.fold(0, (highest, number) => number > highest ? number : highest);

bool _queueName(String key) => isCloudKey(key);

Set<String> queuePagesOf(PendingOp entry) => pagesOf(entry);

Iterable<String> _rowPages(LoadedStrategy strategy, StrategyOp op) =>
    _cachedPages(strategy, targetOf(op));

Iterable<String> _cachedPages(LoadedStrategy strategy, Target target) => [
  for (final digest in switch (target) {
    ElementTarget(:final elementPublicId) => strategy.pagesOfElement(
      elementPublicId,
    ),
    LineupTarget(:final lineupPublicId) => strategy.pagesOfLineupGroup(
      lineupPublicId,
    ),
    _ => const <String>[],
  })
    ?strategy.pageIdOf(digest),
];

Set<String> _pagesShowingRow(
  LoadedStrategy strategy,
  CloudQueue queue,
  Target target,
) => switch (target) {
  ElementTarget() || LineupTarget() => {
    ..._cachedPages(strategy, target),
    ...pagesShowing(queue, target),
  },
  _ => const {},
};

String _groupText(Map<String, Object?> group) {
  switch (encodeJson(group)) {
    case Encoded(:final text):
      storeWork.resultGroupsEncoded++;
      return text;
    case NotEncoded(:final problem):
      throw StateError(problem);
  }
}

_ResultTexts _resultTextsSince(_OnDisk disk, Shown shown) {
  final reuse = shownTakesReuse && disk.encodedThisRun;
  final found = reuse
      ? shownPiecesSince(disk.shown, shown, disk.itemsIn)
      : shownPiecesOf(shown);
  final texts = <ShownPiece, String?>{
    for (final MapEntry(key: piece, value: json) in found.pieces.entries)
      piece: switch (json) {
        final json? => _groupText(json),
        null => null,
      },
    if (!reuse)
      for (final piece in disk.groups.keys)
        if (!found.pieces.containsKey(piece)) piece: null,
  };
  if (shownTakesChecked) {
    final kept = {...disk.groups};
    for (final MapEntry(key: piece, value: text) in texts.entries) {
      text == null ? kept.remove(piece) : kept[piece] = text;
    }
    final whole = shownToGroups(shown);
    if (whole.length != kept.length) throw TakesDiffer.group(null);
    for (final MapEntry(key: piece, value: json) in whole.entries) {
      if (encodeJson(json) case Encoded(:final text) when text == kept[piece]) {
        continue;
      }
      throw TakesDiffer.group('$piece');
    }
  }
  return (texts: texts, members: found.members, whole: !reuse);
}

String? _groupPage(StoreName name, String text) => switch (name) {
  PageReadName(:final digest) => switch (admit(text)) {
    Admitted(:final json) => switch (plainJson(json)) {
      {'page': final String page} when digestOf(page) == digest => page,
      _ => null,
    },
    NotAdmitted() => null,
  },
  _ => null,
};

PageTally _tallyOn(
  LoadedStrategy strategy,
  StrategyRowSet rows,
  String pageId,
) {
  final loaded = strategy.loadedPage(digestOf(pageId));
  final elements = rows.elementsOn(pageId).toList();
  storeWork.rowsTallied += elements.length;
  return PageTally.count(
    elements: elements,
    lineupGroups: rows.lineupGroupsOn(pageId),
    damaged: loaded?.unplaced.length ?? 0,
    newer: loaded?.unknownKinds.length ?? 0,
  );
}

KeptInCloud _syncOf(Account owner, CloudQueue queue, DateTime now) =>
    KeptInCloud(OwnedBy(owner), Tally.of(queue, now));

KeptInCloud _heldSync(CloudOwner owner, List<UnreadableQueueRow> rows) =>
    KeptInCloud(owner, Tally(standing: Standing.held, unreadable: rows.length));

DateTime _storedPrecision(DateTime time) => DateTime.fromMillisecondsSinceEpoch(
  time.millisecondsSinceEpoch,
  isUtc: true,
);

QueueEvent _atStoredPrecision(QueueEvent event) => switch (event) {
  BatchClaimed(:final clientId, :final opIds, :final at, :final elapsed) =>
    BatchClaimed(
      clientId: clientId,
      opIds: opIds,
      at: _storedPrecision(at),
      elapsed: elapsed,
    ),
  TransportFailed(:final attempt, :final failure, :final at) => TransportFailed(
    attempt,
    failure,
    at: _storedPrecision(at),
  ),
  SentByAnOlderBuild(:final opId, :final clientId, :final at) =>
    SentByAnOlderBuild(opId, clientId: clientId, at: _storedPrecision(at)),
  BatchRefused(
    :final attempt,
    :final refusal,
    :final at?,
    :final currentLife,
    :final point,
  ) =>
    BatchRefused(
      attempt,
      refusal,
      point: point,
      at: _storedPrecision(at),
      currentLife: currentLife,
    ),
  _ => event,
};

Counters _higher(Counters a, Counters b) => Counters(
  nextAttempt: a.nextAttempt > b.nextAttempt ? a.nextAttempt : b.nextAttempt,
  nextSession: a.nextSession > b.nextSession ? a.nextSession : b.nextSession,
);

Counters _numbersOf(CloudQueue queue) =>
    Counters(nextAttempt: queue.nextAttempt, nextSession: queue.nextSession);

typedef _BaseApplied = ({
  List<_Write> writes,
  Set<String> pages,
  Set<Target> rows,
});

extension _CloudStore on LibraryStore {
  DateTime _cloudNow() => _storedPrecision(_clock());

  Stored<Change> _cloudChange(_Write write) {
    StorageFailed<Change> wouldNot(String name, String problem) =>
        StorageFailed(WouldNotReadBack(write.area, name, problem));
    Stored<Change> checked(
      String name,
      Map<String, Object?> json,
      bool Function(String text) readsBack,
    ) => switch (encodeJson(json)) {
      NotEncoded(:final problem) => wouldNot(name, problem),
      Encoded(:final text) when readsBack(text) => Done(
        Put(write.area, name, text),
      ),
      Encoded() => wouldNot(name, 'does not read back as written'),
    };
    bool same<T>(CloudRowReading<T> reading, T value) => switch (reading) {
      CloudRowRead(value: final read) => read == value,
      CloudRowUnreadable() => false,
    };
    return switch (write) {
      _PutEntry(:final entry) => checked(
        PendingName(entry.place).name,
        entryToJson(entry),
        (text) => switch (entriesFrom([(entry.place, text)])) {
          EntriesRead(:final entries) => entries.single == entry,
          EntriesUnreadable() => false,
        },
      ),
      _PutAttempt(:final attempt) => checked(
        AttemptName(attempt.number).name,
        attemptToJson(attempt),
        (text) => same(attemptFromText(attempt.number, text), attempt),
      ),
      _PutFacts(:final owner, :final facts, :final role) => checked(
        const CloudName().name,
        factsToJson(owner, facts, role: role),
        (text) =>
            same(factsFromText(text), CloudFacts(owner, facts, role: role)),
      ),
      _PutPictures(:final stored) => checked(
        AssetsName(digestOf(stored.page)).name,
        picturesToJson(stored),
        (text) => same(picturesFromText(text), stored),
      ),
      _PutNumbers(:final numbers) => checked(
        const NumbersName().name,
        countersToJson(numbers),
        (text) => same(countersFromText(text), numbers),
      ),
      _PutLanded(:final work) => checked(
        LandedName(work.attempt, work.position).name,
        landedToJson(work),
        (text) => same(landedFromText(work.attempt, work.position, text), work),
      ),
      _PutGroup(:final piece, :final text) =>
        shownPieceReadsBack(piece, text)
            ? Done(Put(write.area, _groupName(piece), text))
            : wouldNot(_groupName(piece), 'does not read back as written'),
      _ => throw StateError('$write is not a cloud row'),
    };
  }

  Future<_QueueLoad> _queueOf(LoadedStrategy strategy) async {
    if (_queues[strategy.digest] case final loaded?) {
      return _QueueLoaded(loaded);
    }
    final area = strategy.area;
    final storeArea = StrategyArea(strategy.digest);
    final listed = _summaries[strategy.digest];
    final unreadable = <UnreadableQueueRow>[];
    void cannotRead(String name, String problem) =>
        unreadable.add(UnreadableQueueRow(strategy.refOf(name), problem));
    var facts = StrategyFacts.fresh;
    StrategyRole role = const RoleUnknown();
    CloudOwner owner = const OwnerUnreadable();
    switch (await _lease.read(area, const CloudName().name)) {
      case KeyNotRead(:final failure):
        return _QueueNotRead(failure);
      case KeyMissing():
        cannotRead(const CloudName().name, 'the cloud facts row is missing');
      case KeyHeld(:final value):
        owner = ownerFromText(value);
        switch (factsFromText(value)) {
          case CloudRowRead(:final value):
            facts = value.facts;
            role = value.role;
          case CloudRowUnreadable(:final problem):
            cannotRead(const CloudName().name, problem);
        }
    }
    final stored = <(int, String)>[];
    switch (await _lease.entries(area, pendingPrefix)) {
      case StorageFailed(:final failure):
        return _QueueNotRead(failure);
      case Done(:final value):
        for (final (:key, :value) in value) {
          switch (readName(storeArea, key)) {
            case PendingName(:final place):
              stored.add((place, value));
            case _:
              cannotRead(key, 'a queue row this build does not name');
          }
        }
    }
    final attempts = <int, AttemptFact>{};
    switch (await _lease.entries(area, attemptPrefix)) {
      case StorageFailed(:final failure):
        return _QueueNotRead(failure);
      case Done(:final value):
        for (final (:key, :value) in value) {
          switch (readName(storeArea, key)) {
            case AttemptName(:final number):
              switch (attemptFromText(number, value)) {
                case CloudRowRead(:final value):
                  attempts[number] = value;
                case CloudRowUnreadable(:final problem):
                  cannotRead(key, problem);
              }
            case _:
              cannotRead(key, 'a queue row this build does not name');
          }
        }
    }
    final landed = <LandedWork>[];
    switch (await _lease.entries(area, landedPrefix)) {
      case StorageFailed(:final failure):
        return _QueueNotRead(failure);
      case Done(:final value):
        for (final (:key, :value) in value) {
          switch (readName(storeArea, key)) {
            case LandedName(:final attempt, :final position):
              switch (landedFromText(attempt, position, value)) {
                case CloudRowRead(:final value):
                  landed.add(value);
                case CloudRowUnreadable(:final problem):
                  cannotRead(key, problem);
              }
            case _:
              cannotRead(key, 'a queue row this build does not name');
          }
        }
    }
    landed.sort((a, b) => a.compareTo(b));
    final pictures = <String, StoredPictures?>{};
    switch (await _lease.entries(area, assetsPrefix)) {
      case StorageFailed(:final failure):
        return _QueueNotRead(failure);
      case Done(:final value):
        for (final (:key, :value) in value) {
          if (readName(storeArea, key) case AssetsName(:final digest)) {
            pictures[digest] = switch (picturesFromText(value)) {
              CloudRowRead(:final value) when namesId(digest, value.page) =>
                value,
              _ => null,
            };
          }
        }
    }
    var groups = <ShownPiece, String>{};
    final resultKeys = <String>[];
    final resultsUnread = <UnreadableQueueRow>[];
    void resultsCannotRead(String name, String problem) =>
        resultsUnread.add(UnreadableQueueRow(strategy.refOf(name), problem));
    switch (await _lease.entries(area, readPrefix)) {
      case StorageFailed(:final failure):
        return _QueueNotRead(failure);
      case Done(:final value):
        for (final (:key, :value) in value) {
          resultKeys.add(key);
          storeWork.resultPiecesRead++;
          storeWork.resultCharsRead += value.length;
          switch (readName(storeArea, key)) {
            case HeaderReadName():
              groups[const ListPiece()] = value;
            case ItemsReadName(:final piece):
              groups[ItemsPiece(piece)] = value;
            case final PageReadName name:
              switch (_groupPage(name, value)) {
                case final page?:
                  groups[PagePiece(page)] = value;
                case null:
                  resultsCannotRead(key, 'stored results for another page');
              }
            case _:
              resultsCannotRead(key, 'a queue row this build does not name');
          }
        }
    }
    var shown = Shown.nothing;
    switch (shownFromGroups(groups)) {
      case ShownRead(shown: final read):
        shown = read.withTrashedPages(strategy.pages);
      case ShownUnreadable(:final piece, :final problem):
        resultsCannotRead(_groupName(piece), problem);
    }
    final heldBeforeEntries = unreadable.length;
    final List<QueueEntry> entries;
    switch (entriesFrom(stored)) {
      case EntriesRead(entries: final read):
        entries = read;
      case EntriesUnreadable(:final place, :final problem):
        cannotRead(PendingName(place).name, problem);
        entries = const [];
    }
    if (_numbersHold case final row?) unreadable.add(row);
    final storedHeader = switch (strategy.header) {
      HeaderPlaced(row: final ReadableStrategy header) => header,
      _ => null,
    };
    if ((storedHeader, shown.trashListed) case (
      final header?,
      TrashUnreadable(:final problem),
    )) {
      final report = StoredTrashUnreadable(
        strategyPublicId: header.publicId,
        problem: problem,
      );
      _trashUnreadable.add(report);
      _emit(report);
    }
    if (resultsUnread.isNotEmpty &&
        (unreadable.isNotEmpty || storedHeader == null)) {
      unreadable.insertAll(heldBeforeEntries, resultsUnread);
    }
    if (unreadable.isNotEmpty) {
      if (strategy.header case HeaderPlaced(
        row: final ReadableStrategy header,
      ) when _summaries.containsKey(strategy.digest)) {
        if (await _loadUnchecked(strategy, strategy.pageDigests)
            case StorageFailed(:final failure)) {
          return _QueueNotRead(failure);
        }
        _keepInMemory(
          strategy.digest,
          LibraryStore._summaryOf(
            strategy,
            header,
            const {},
          ).withSync(_heldSync(owner, unreadable)),
        );
      }
      _checked(strategy.digest, listed);
      return _QueueHeld(unreadable, owner);
    }
    final account = switch (owner) {
      OwnedBy(:final account) => account,
      OwnerUnreadable() => throw StateError('an unread owner was not held'),
    };
    final dropped = resultsUnread.firstOrNull;
    if (dropped != null) {
      if (await _loadUnchecked(strategy, strategy.pageDigests)
          case StorageFailed(:final failure)) {
        return _QueueNotRead(failure);
      }
      shown = Shown.ofStoredRows(
        _baseRows(strategy, storedHeader!, strategy.pageDigests),
        owing: {
          for (final entry in entries.whereType<PendingOp>()) ...pagesOf(entry),
        },
      );
      groups = {
        for (final MapEntry(:key, :value) in shownToGroups(shown).entries)
          key: _groupText(value),
      };
    }
    final pending = entries.whereType<PendingOp>();
    final mentioned = Counters(
      nextAttempt: [
        _highest(attempts.keys) + 1,
        for (final work in landed) work.attempt + 1,
        for (final entry in pending) entry.retriedAfter + 1,
        facts.accessLostAt + 1,
        facts.accessConfirmedAt + 1,
        if (facts.upgradeTold case UpgradeToldTo(:final attempt)) attempt + 1,
      ].fold(1, (most, next) => next > most ? next : most),
      nextSession: [
        2,
        for (final entry in pending) entry.authoredIn + 1,
      ].fold(1, (most, next) => next > most ? next : most),
    );
    _numbers = _higher(_numbers, mentioned);
    final kept = _sessions[strategy.digest];
    final onDisk = CloudQueue(
      entries: entries,
      attempts: attempts,
      landed: landed,
      nextAttempt: _numbers.nextAttempt,
      nextSession: _numbers.nextSession,
      shown: switch (kept) {
        (shown: final memory, session: _)
            when memory.inNewSession().withoutMarks() == shown =>
          memory,
        _ => shown,
      },
      strategy: facts,
      session:
          kept?.session ??
          QueueSession(connected: false, build: _build, number: 0),
    );
    final current = onDisk;
    final loaded = _LoadedQueue(
      _OnDisk(
        entries: {for (final entry in entries) entry.place: entry},
        attempts: {...attempts},
        owner: account,
        facts: facts,
        landed: {
          for (final work in landed) (work.attempt, work.position): work,
        },
        groups: groups,
        shown: shown,
        role: role,
        pictures: pictures,
      ),
      current,
      account,
    );
    _queues[strategy.digest] = loaded;
    if (_disagreement(
          strategy,
          current.shown,
          membership: true,
          pages: strategy.loadedPages,
        )
        case final reason?) {
      _refuse(strategy, reason);
      return _QueueLoaded(loaded);
    }
    if (dropped != null) {
      final saved = await _commit<void, CommitRefusal>([
        for (final key in resultKeys) _DeleteName(area, key),
        for (final MapEntry(key: piece, value: text) in groups.entries)
          _PutGroup(area, piece, text),
      ], () {});
      switch (saved) {
        case Saved():
          final report = StoredResultsDropped(
            strategyPublicId: storedHeader!.publicId,
            group: dropped.ref.name,
            problem: dropped.problem,
          );
          _resultsDropped.add(report);
          _emit(report);
        case NotSaved(:final failure) || SaveInDoubt(:final failure):
          _forgetCloud(strategy.digest);
          return _QueueNotRead(failure);
        case NothingToSave() || Refused():
          throw StateError('dropping stored results wrote nothing');
      }
    }
    if (_summaries[strategy.digest] case final summary?) {
      _keepInMemory(
        strategy.digest,
        summary.withSync(_syncOf(account, current, _cloudNow())),
      );
    }
    _checked(strategy.digest, listed);
    return _QueueLoaded(loaded);
  }

  void _checked(String digest, StrategySummary? listed) {
    final wasUnchecked = _unchecked.remove(digest);
    if (_summaries[digest] case final summary?
        when wasUnchecked || summary != listed) {
      _emit(
        StrategyRefreshed(strategyPublicId: summary.publicId, summary: summary),
      );
    }
  }

  Future<_CloudOpen> _openCloud(String strategyPublicId) async {
    if (_refusedThisSession[digestOf(strategyPublicId)] case final refusal?) {
      return _CloudRefused(refusal);
    }
    final LoadedStrategy strategy;
    switch (await _strategy(strategyPublicId)) {
      case Found(:final value):
        strategy = value;
      case NotFound():
        return _CloudRefused(NoSuchStrategy(strategyPublicId));
      case NotRead(:final failure):
        return _CloudUnread(failure);
      case InUnreadableStrategy(:final listing):
        return _CloudRefused(StrategyNotReadable(listing.ref));
    }
    final ReadableStrategy header;
    switch (strategy.header) {
      case HeaderPlaced(row: final ReadableStrategy row):
        header = row;
      case HeaderPlaced(row: final UnreadableStrategy row):
        return _CloudRefused(UnreadableRowInTheWay(row));
      case HeaderUnplaced() || HeaderAbsent():
        return _CloudRefused(NoSuchStrategy(strategyPublicId));
    }
    if (strategy.keeping == Keeping.here) {
      return _CloudRefused(NotACloudStrategy(strategyPublicId));
    }
    return switch (await _queueOf(strategy)) {
      _QueueLoaded() when _refusedThisSession.containsKey(strategy.digest) =>
        _CloudRefused(_refusedThisSession[strategy.digest]!),
      _QueueLoaded(:final queue) => _CloudReady(strategy, header, queue),
      _QueueHeld(:final rows, :final owner) => _CloudHeld(
        strategy,
        header,
        rows,
        owner,
      ),
      _QueueNotRead(:final failure) => _CloudUnread(failure),
    };
  }

  void _forgetCloud(String digest) {
    _strategies.remove(digest);
    _queues.remove(digest);
  }

  StoredRowsDisagree _refuse(LoadedStrategy strategy, String reason) {
    if (strategy.digest == _addingCloud) return StoredRowsDisagree(reason);
    final held = _refusedThisSession[strategy.digest];
    final refusal = held != null && held.reason == reason
        ? held
        : StoredRowsDisagree(
            reason,
            serial: ++_refusalsMade,
            strategyPublicId: strategy.strategyId,
          );
    _refusedThisSession[strategy.digest] = refusal;
    _forgetCloud(strategy.digest);
    if (strategy.strategyId case final id? when !identical(held, refusal)) {
      _emit(StrategyRefused(strategyPublicId: id, refusal: refusal));
    }
    return refusal;
  }

  Future<Stored<void>> _checkedPages(
    LoadedStrategy strategy,
    Iterable<String> pageDigests,
  ) async {
    final queue = _queues[strategy.digest];
    if (queue == null) {
      throw StateError('a cloud page is checked against a queue not loaded');
    }
    for (final digest in pageDigests) {
      if (strategy.isLoaded(digest) || !strategy.hasPageRow(digest)) continue;
      switch (await _readPage(strategy, digest)) {
        case StorageFailed(:final failure):
          return StorageFailed(failure);
        case Done(value: final page):
          if (_pageDisagreement(
                strategy.pageIdOf(digest)!,
                page,
                queue.current.shown,
              )
              case final reason?) {
            throw _RowsDisagree(_refuse(strategy, reason));
          }
          _addPage(strategy, digest, page);
      }
    }
    return done;
  }

  StrategyRowSet _baseRows(
    LoadedStrategy strategy,
    ReadableStrategy header,
    Iterable<String> digests,
  ) {
    final elements = <ElementRow>[];
    final groups = <LineupGroupRow>[];
    for (final digest in digests) {
      if (strategy.loadedPage(digest) case final loaded?) {
        elements.addAll(loaded.elements.values);
        groups.addAll(loaded.lineupGroups.values);
        storeWork.rowsDrawn +=
            loaded.elements.length + loaded.lineupGroups.length;
      }
    }
    return StrategyRowSet(
      strategy: header,
      pages: strategy.pages,
      settings: strategy.allSettings,
      elements: elements,
      lineupGroups: groups,
    );
  }

  ReadableStrategy _baseHeader(LoadedStrategy strategy, ReadableStrategy or) =>
      switch (strategy.header) {
        HeaderPlaced(row: final ReadableStrategy row) => row,
        _ => or,
      };

  Future<Stored<StrategyRowSet>> _visibleFor(
    LoadedStrategy strategy,
    ReadableStrategy header,
    CloudQueue? queue,
    Pages pages,
  ) async {
    switch (await _baseFor(strategy, header, queue, pages)) {
      case StorageFailed(:final failure):
        return StorageFailed(failure);
      case Done(value: final base):
        storeWork.rowsMadeVisible +=
            base.elements.length + base.lineupGroups.length;
        if (queue == null) return Done(base);
        return Done(_throughReader(base, visibleOver(base, queue, pages)));
    }
  }

  Future<Stored<StrategyRowSet>> _baseFor(
    LoadedStrategy strategy,
    ReadableStrategy header,
    CloudQueue? queue,
    Pages pages,
  ) async {
    final digests = [
      for (final digest in _wantedPages(strategy, queue, pages))
        if (strategy.hasPageRow(digest)) digest,
    ];
    final loaded = queue == null
        ? await _loadUnchecked(strategy, digests)
        : await _checkedPages(strategy, digests);
    if (loaded case StorageFailed(:final failure)) {
      return StorageFailed(failure);
    }
    return Done(_baseRows(strategy, header, digests));
  }

  Future<Stored<Set<String>>> _copiedNotAllDrawn(
    _CloudReady cloud,
    CloudQueue queue,
    List<StrategyOp> asked,
  ) async {
    final sources = {
      for (final op in asked)
        if (op case PageAddOp(copyContentFromPagePublicId: final source?))
          source,
    };
    final notAllDrawn = <String>{};
    for (final source in sources) {
      switch (await _baseFor(
        cloud.strategy,
        cloud.header,
        queue,
        SomePages([source]),
      )) {
        case StorageFailed(:final failure):
          return StorageFailed(failure);
        case Done(value: final base):
          if (!drawsAllQueuedOn(base, queue, source)) notAllDrawn.add(source);
      }
    }
    return Done(notAllDrawn);
  }

  Future<Stored<StrategyRowSet>> _drawnRows(
    LoadedStrategy strategy,
    ReadableStrategy header,
    CloudQueue queue,
    Set<Target> targets,
  ) async {
    final pages = {
      for (final target in targets)
        ..._pagesShowingRow(strategy, queue, target),
    };
    final digests = strategy.digestsOfRowsAmong(pages);
    if (await _checkedPages(strategy, digests) case StorageFailed(
      :final failure,
    )) {
      return StorageFailed(failure);
    }
    final elements = <ElementRow>[];
    final groups = <LineupGroupRow>[];
    for (final digest in digests) {
      final loaded = strategy.loadedPage(digest);
      if (loaded == null) continue;
      for (final target in targets) {
        if (target case ElementTarget(:final elementPublicId)) {
          elements.addAll([?loaded.elements[digestOf(elementPublicId)]]);
        }
      }
      groups.addAll(loaded.lineupGroups.values);
    }
    storeWork.rowsMadeVisible += elements.length + groups.length;
    final base = StrategyRowSet(
      strategy: header,
      pages: strategy.pages,
      settings: strategy.allSettings,
      elements: elements,
      lineupGroups: groups,
    );
    final drawn = _throughReader(
      base,
      visibleOver(base, queue, SomePages(pages)),
    );
    if (shownTakesChecked) {
      final counted = storeWork._drawing;
      final StrategyRowSet whole;
      switch (await _visibleFor(strategy, header, queue, SomePages(pages))) {
        case StorageFailed(:final failure):
          return StorageFailed(failure);
        case Done(:final value):
          whole = value;
      }
      storeWork._onlyChecked(counted);
      keptChecks.rows += targets.length;
      for (final target in targets) {
        if (_drawnRowOf(drawn, target) != _drawnRowOf(whole, target)) {
          throw StateError(
            '$target is drawn differently on its own than with its pages',
          );
        }
      }
      if (!const ListEquality<PageRow>().equals(
            drawn.pages.toList(),
            whole.pages.toList(),
          ) ||
          drawn.strategy != whole.strategy) {
        throw StateError('the page list is drawn differently on its own');
      }
    }
    return Done(drawn);
  }

  Future<Stored<StrategySummary?>> _keptSummary(
    _CloudReady cloud,
    ReadableStrategy header,
    CloudQueue next,
    Set<Target> changedRows,
    Set<String> changedPages,
    StrategySummary previous,
    Account owner,
    DateTime now,
  ) async {
    final strategy = cloud.strategy;
    if (_copiesAPage(next)) {
      cloud.queue.tallies = null;
      return const Done(null);
    }
    final StrategyRowSet listed;
    switch (await _drawnRows(strategy, header, next, const {})) {
      case StorageFailed(:final failure):
        return StorageFailed(failure);
      case Done(:final value):
        listed = value;
    }
    final tallies = cloud.queue.tallies;
    if (tallies == null || !tallies.drawsTheSameHeader(listed)) {
      cloud.queue.tallies = _Tallies(
        createdAtOf(listed.strategy),
        listed.pages.toList(),
      );
      return const Done(null);
    }
    final queued = _queuedTargets(cloud.queue.disk, next);
    final changed = {
      for (final target in {...changedRows, ...queued})
        if (target is ElementTarget || target is LineupTarget) target,
    };
    final items = {
      ...changed,
      if (changed.any((target) => target is LineupTarget))
        for (final op in [
          for (final entry in next.entries)
            if (entry is PendingOp) entry.op,
          for (final work in next.landed) work.op,
        ])
          if (targetOf(op) case final LineupTarget target) target,
    };
    final StrategyRowSet drawn;
    switch (await _drawnRows(strategy, header, next, items)) {
      case StorageFailed(:final failure):
        return StorageFailed(failure);
      case Done(:final value):
        drawn = value;
    }
    final pages = {for (final page in listed.pages) page.publicId};
    final was = cloud.queue.current;
    final involved = {
      ...changedPages,
      for (final target in items) ...[
        ?tallies.pageOf[_keyOf(target, header.publicId)],
        ...pagesShowing(was, target),
        ..._pagesShowingRow(strategy, next, target),
        if (_drawnRowOf(drawn, target)
            case ElementRow(:final pagePublicId) ||
                LineupGroupRow(:final pagePublicId))
          pagePublicId,
      ],
      for (final page in pages)
        if (!tallies.kept.containsKey(page) &&
            !previous.tallies.containsKey(page))
          page,
    };
    final unkept = [
      for (final page in involved)
        if (pages.contains(page) && !tallies.kept.containsKey(page)) page,
    ];
    if (unkept.isNotEmpty) {
      switch (await _visibleFor(strategy, header, next, SomePages(unkept))) {
        case StorageFailed(:final failure):
          return StorageFailed(failure);
        case Done(:final value):
          for (final page in unkept) {
            tallies.build(page, value);
          }
      }
    }
    for (final target in items) {
      tallies.place(
        _keyOf(target, header.publicId),
        _drawnRowOf(drawn, target),
      );
    }
    PageTally tallyOf(String page) => switch (tallies.kept[page]) {
      final index? => switch (strategy.loadedPage(digestOf(page))) {
        final loaded? => index.tally(
          damaged: loaded.unplaced.length,
          newer: loaded.unknownKinds.length,
        ),
        null => index.tally(damaged: 0, newer: 0),
      },
      null => previous.tallies[page] ?? PageTally.empty,
    };
    return Done(
      StrategySummary.of(
        strategy: listed.strategy,
        pages: listed.pages,
        settings: listed.settings,
        tallies: {for (final page in pages) page: tallyOf(page)},
        elsewhere: strategy.elsewhere,
        sync: _syncOf(owner, next, now),
      ),
    );
  }

  Set<String> _wantedPages(
    LoadedStrategy strategy,
    CloudQueue? queue,
    Pages pages,
  ) => switch ((queue, pages)) {
    (_, AllPages()) => strategy.pageDigests,
    (null, SomePages(:final pages)) => {
      for (final page in pages) digestOf(page),
    },
    (final queue?, SomePages(pages: final asked)) => {
      for (final page in {
        ...pagesToLoad(queue, pages),
        for (final entry in entriesForPages(queue, asked).$1)
          ..._pagesShowingRow(strategy, queue, targetOf(entry.op)),
        for (final work in queue.landed)
          ..._pagesShowingRow(strategy, queue, targetOf(work.op)),
      })
        digestOf(page),
    },
  };
  StrategyRowSet _throughReader(StrategyRowSet base, StrategyRowSet drawn) {
    final everywhere = RowSpot(names: (_) => true);
    Admission stored(Row row) => admit(canonicalJson(row.toJson()));
    final checked = <Row>[
      for (final row in drawn.elements)
        if (row case final LiveElement live
            when !identical(base.element(live.publicId), live) &&
                !_canRead.element(live.payload))
          if (ElementRow.parse(
                stored(live),
                spot: everywhere,
                page: everywhere,
                canRead: _canRead.element,
              )
              case Placed(:final row))
            row,
      for (final row in drawn.lineupGroups)
        if (row case final LiveLineupGroup live
            when !identical(base.lineupGroup(live.publicId), live) &&
                !_canRead.lineupGroup(live.payload))
          if (LineupGroupRow.parse(
                stored(live),
                spot: everywhere,
                page: everywhere,
                strategy: everywhere,
                canRead: _canRead.lineupGroup,
              )
              case Placed(:final row))
            row,
    ];
    return checked.isEmpty ? drawn : drawn.withRows(checked);
  }

  ({List<_Write> writes, Set<String> pages}) _queueWrites(
    LoadedStrategy strategy,
    _OnDisk disk,
    Account owner,
    CloudQueue next,
    StrategyRole role,
  ) {
    final area = strategy.area;
    final writes = <_Write>[];
    final pages = <String>{};
    Iterable<String> pagesOf(PendingOp entry) => {
      ...queuePagesOf(entry),
      ..._rowPages(strategy, entry.op),
    };
    Iterable<String> landedPages(LandedWork work) => [
      ...pagesNeeded(work.op),
      ?pageMadeBy(work.op),
      ..._rowPages(strategy, work.op),
    ];
    final kept = <int>{};
    for (final entry in next.entries) {
      kept.add(entry.place);
      final before = disk.entries[entry.place];
      if (identical(before, entry) || before == entry) continue;
      writes.add(_PutEntry(area, entry));
      if (entry case final PendingOp op) pages.addAll(pagesOf(op));
      if (before case final PendingOp op) pages.addAll(pagesOf(op));
    }
    for (final MapEntry(key: place, value: entry) in disk.entries.entries) {
      if (!kept.contains(place)) {
        writes.add(_DeleteName(area, PendingName(place).name));
        if (entry case final PendingOp op) pages.addAll(pagesOf(op));
      }
    }
    for (final attempt in next.attempts.values) {
      if (disk.attempts[attempt.number] != attempt) {
        writes.add(_PutAttempt(area, attempt));
      }
    }
    for (final number in disk.attempts.keys) {
      if (!next.attempts.containsKey(number)) {
        writes.add(_DeleteName(area, AttemptName(number).name));
      }
    }
    if (next.strategy != disk.facts ||
        owner != disk.owner ||
        role != disk.role) {
      writes.add(_PutFacts(area, owner, next.strategy, role: role));
    }
    final landed = {
      for (final work in next.landed) (work.attempt, work.position): work,
    };
    for (final MapEntry(key: at, value: work) in landed.entries) {
      if (disk.landed[at] != work) writes.add(_PutLanded(area, work));
      if (!disk.landed.containsKey(at)) pages.addAll(landedPages(work));
    }
    for (final MapEntry(key: at, value: work) in disk.landed.entries) {
      if (!landed.containsKey(at)) {
        writes.add(_DeleteName(area, LandedName(at.$1, at.$2).name));
        pages.addAll(landedPages(work));
      }
    }
    return (writes: writes, pages: pages);
  }

  List<_Write> _resultWrites(
    String area,
    _OnDisk disk,
    _ResultTexts? results,
  ) => [
    for (final MapEntry(key: piece, value: text)
        in results?.texts.entries ?? const <MapEntry<ShownPiece, String?>>[])
      if (text == null && disk.groups.containsKey(piece))
        _DeleteName(area, _groupName(piece))
      else if (text != null && disk.groups[piece] != text)
        _PutGroup(area, piece, text),
  ];

  List<_Write> _picturesWrites(String area, _OnDisk disk, _Taken taken) => [
    for (final MapEntry(key: digest, value: stored) in taken.pictures.entries)
      if (stored == null && disk.pictures.containsKey(digest))
        _DeleteName(area, AssetsName(digest).name)
      else if (stored != null && disk.pictures[digest] != stored)
        _PutPictures(area, stored),
  ];

  void _written(
    _OnDisk disk,
    Account owner,
    CloudQueue next,
    _ResultTexts? results,
    StrategyRole role,
    _Taken taken,
  ) {
    disk.role = role;
    for (final MapEntry(key: digest, value: stored) in taken.pictures.entries) {
      if (stored == null) {
        disk.pictures.remove(digest);
      } else {
        disk.pictures[digest] = stored;
      }
    }
    disk.entries
      ..clear()
      ..addAll({for (final entry in next.entries) entry.place: entry});
    disk.attempts
      ..clear()
      ..addAll(next.attempts);
    disk.owner = owner;
    disk.facts = next.strategy;
    disk.landed
      ..clear()
      ..addAll({
        for (final work in next.landed) (work.attempt, work.position): work,
      });
    if (results != null) {
      if (results.whole) disk.itemsIn.clear();
      for (final MapEntry(key: piece, value: members)
          in results.members.entries) {
        members.isEmpty
            ? disk.itemsIn.remove(piece)
            : disk.itemsIn[piece] = members;
      }
      for (final MapEntry(key: piece, value: text) in results.texts.entries) {
        text == null ? disk.groups.remove(piece) : disk.groups[piece] = text;
      }
      disk.encodedThisRun = true;
    }
    disk.shown = next.shown;
  }

  Future<Stored<StrategySummary>> _cloudSummaryAll(
    LoadedStrategy strategy,
    ReadableStrategy header,
    Account owner,
    CloudQueue queue,
  ) async {
    final StrategyRowSet rows;
    switch (await _visibleFor(strategy, header, queue, const AllPages())) {
      case StorageFailed(:final failure):
        return StorageFailed(failure);
      case Done(:final value):
        rows = value;
    }
    return Done(
      StrategySummary.of(
        strategy: rows.strategy,
        pages: rows.pages,
        settings: rows.settings,
        tallies: {
          for (final page in rows.pages)
            page.publicId: _tallyOn(strategy, rows, page.publicId),
        },
        elsewhere: strategy.elsewhere,
        sync: _syncOf(owner, queue, _cloudNow()),
      ),
    );
  }

  Future<Stored<_BaseApplied>> _applyBase(
    LoadedStrategy strategy,
    List<RowDecision> decisions,
  ) async {
    final area = strategy.area;
    final checked = <String>{};
    final leaving = <String>{};
    final items = _ItemDigests(strategy);
    for (final decision in decisions) {
      switch (decision) {
        case RowTaken(row: final ElementRow row):
          checked
            ..add(items.of(row.pagePublicId))
            ..addAll(strategy.pagesOfElementAt(items.of(row.publicId)));
        case RowTaken(row: final LineupGroupRow row):
          checked
            ..add(items.of(row.pagePublicId))
            ..addAll(strategy.pagesOfLineupGroupAt(items.of(row.publicId)));
        case ItemLeft(:final page) || UnreadableLeft(:final page):
          checked.add(items.of(page));
        case PageLeft(:final page):
          leaving.add(items.of(page));
        case RowTaken() || RowKept() || SettingsLeft():
          break;
      }
    }
    if (await _checkedPages(strategy, {...checked, ...leaving})
        case StorageFailed(:final failure)) {
      return StorageFailed(failure);
    }
    for (final digest in {...checked, ...leaving}) {
      items.learnPage(digest);
    }
    final before = <String, (StoreName, Held)>{};
    final gone = <String>{};
    final pages = <String>{};
    final rows = <Target>{};
    Row? held(StoreName name) => switch (strategy.heldUnder(name)) {
      HeldRow(:final row) => row,
      HeldNothing() || HeldUnplaced() => null,
    };
    void remember(StoreName name) =>
        before.putIfAbsent(name.name, () => (name, strategy.heldUnder(name)));
    void drop(StoreName name) {
      remember(name);
      switch (held(name)) {
        case final ElementRow row:
          rows.add(ElementTarget(row.publicId));
          strategy.forgetRow(row);
        case final LineupGroupRow row:
          rows.add(LineupTarget(row.publicId));
          strategy.forgetRow(row);
        case final row?:
          strategy.forgetRow(row);
        case null:
          if (strategy.heldUnder(name) is HeldUnplaced) {
            gone.add(name.name);
            strategy.forgetUnplaced(name);
          }
      }
    }

    void dropPageAt(String digest) {
      if (strategy.pageIdOf(digest) case final page?) pages.add(page);
      remember(PageName(digest));
      remember(SettingsName(digest));
      if (strategy.loadedPage(digest) case final loaded?) {
        for (final row in loaded.elements.values) {
          remember(nameOf(row));
          rows.add(ElementTarget(row.publicId));
        }
        for (final row in loaded.lineupGroups.values) {
          remember(nameOf(row));
          rows.add(LineupTarget(row.publicId));
        }
        for (final row in loaded.unplaced.values) {
          gone.add(row.ref.name);
        }
        for (final row in loaded.unknownKinds) {
          gone.add(row.key);
        }
      }
      for (final name in [PageName(digest), SettingsName(digest)]) {
        if (strategy.heldUnder(name) is HeldUnplaced) {
          gone.add(name.name);
          strategy.forgetUnplaced(name);
        }
      }
      strategy.forgetPage(digest);
    }

    void put(Row row) {
      final name = nameOf(row);
      remember(name);
      switch (row) {
        case ElementRow(:final publicId):
          rows.add(ElementTarget(publicId));
        case LineupGroupRow(:final publicId):
          rows.add(LineupTarget(publicId));
        case _:
          break;
      }
      if (row case PageRow(:final publicId)) {
        final page = digestOf(publicId);
        if (!strategy.hasPageRow(page)) pages.add(publicId);
        if (!strategy.hasPageRow(page) && !strategy.isLoaded(page)) {
          strategy.addLoadedPage(page, LoadedPage());
        }
      }
      strategy.keepRow(row);
      switch (row) {
        case ElementRow(pagePublicId: final publicId) ||
            LineupGroupRow(pagePublicId: final publicId):
          pages.add(publicId);
        case _:
          break;
      }
    }

    void unchanged(Row row) {
      switch (strategy.heldUnder(items.nameOf(row))) {
        case HeldRow(row: final held)
            when shownTakesChecked &&
                !sameJsonTree(held.toJsonView(), row.toJsonView()):
          final reason =
              '${row.key} holds other contents here than a result the '
              'queue found unchanged';
          throw _RowsDisagree(_refuse(strategy, reason));
        case HeldRow():
          break;
        case HeldNothing() || HeldUnplaced():
          throw _RowsDisagree(
            _refuse(
              strategy,
              '${row.key} is held unchanged by the queue, but no readable '
              'copy is stored here',
            ),
          );
      }
    }

    StoreName itemName(Target target, String page) => switch (target) {
      ElementTarget(:final elementPublicId) => ElementName(
        items.of(page),
        items.of(elementPublicId),
      ),
      LineupTarget(:final lineupPublicId) => LineupName(
        items.of(page),
        items.of(lineupPublicId),
      ),
      _ => throw StateError('$target is not an item on a page'),
    };

    final decidedInTake = <RowKey>{};
    for (final decision in decisions) {
      switch (decision) {
        case RowTaken(:final row):
          decidedInTake.add(row.key);
          put(row);
        case RowKept(:final row):
          decidedInTake.add(row.key);
        case ItemLeft(:final target, :final page):
          drop(itemName(target, page));
          pages.add(page);
        case PageLeft(:final page):
          dropPageAt(digestOf(page));
          pages.add(page);
        case SettingsLeft(:final page):
          drop(SettingsName(items.of(page)));
        case UnreadableLeft(:final page, :final carried):
          if (strategy.loadedPage(items.of(page)) case final loaded?) {
            for (final row in loaded.unknownKinds) {
              gone.add(row.key);
            }
            loaded.unknownKinds.clear();
          }
          pages.add(page);
          if (shownTakesChecked) {
            for (final row in carried) {
              if (!decidedInTake.contains(row.key)) unchanged(row);
            }
          }
          decidedInTake.clear();
      }
    }
    if (shownTakesChecked) {
      for (final target in rows) {
        final copies = switch (target) {
          ElementTarget(:final elementPublicId) => strategy.pagesOfElement(
            elementPublicId,
          ),
          LineupTarget(:final lineupPublicId) => strategy.pagesOfLineupGroup(
            lineupPublicId,
          ),
          _ => const <String>[],
        };
        if (copies.length > 1) {
          throw _RowsDisagree(
            _refuse(strategy, '$target is held on more than one page here'),
          );
        }
      }
    }
    final writes = <_Write>[
      for (final name in gone) _DeleteName(area, name),
      for (final (name, was) in before.values)
        ...switch ((was, held(name))) {
          (HeldRow(:final row), final now?) when _comparedEqual(now, row) =>
            const <_Write>[],
          (_, final now?) => [_PutRow(area, now)],
          (HeldRow() || HeldUnplaced(), null) => [_DeleteName(area, name.name)],
          (HeldNothing(), null) => const <_Write>[],
        },
    ];
    return Done((writes: writes, pages: pages, rows: rows));
  }

  Future<Saving<T, CommitRefusal>> _finishCloud<T>(
    _CloudReady cloud,
    CloudQueue proposed,
    List<RowDecision> decisions,
    Set<String> edited,
    T Function(StrategySummary summary) take, {
    _Taken? taken,
  }) async {
    final results = taken ?? _Taken();
    storeWork.rowsDecided += decisions.length;
    final strategy = cloud.strategy;
    final digest = strategy.digest;
    final area = strategy.area;
    final disk = cloud.queue.disk;
    final pagesBefore = strategy.pages.toList();
    final numbersBefore = _numbers;
    void asBefore() {
      _strategies.remove(digest);
      cloud.queue.tallies = null;
      _numbers = numbersBefore;
    }

    try {
      final next = proposed;
      final _BaseApplied base;
      switch (await _applyBase(strategy, decisions)) {
        case StorageFailed(:final failure):
          asBefore();
          return NotSaved(failure);
        case Done(:final value):
          base = value;
      }
      final owner = cloud.queue.owner;
      final role = results.role ?? disk.role;
      final queued = _queueWrites(strategy, disk, owner, next, role);
      final unchanged = identical(next.shown, disk.shown);
      final shown = unchanged ? null : _resultTextsSince(disk, next.shown);
      final header = _baseHeader(strategy, cloud.header);
      final previous = _summaries[digest];
      final StrategySummary summary;
      if (previous == null) {
        cloud.queue.tallies = null;
        switch (await _cloudSummaryAll(strategy, header, owner, next)) {
          case StorageFailed(:final failure):
            asBefore();
            return NotSaved(failure);
          case Done(:final value):
            summary = value;
        }
      } else {
        final changedPages = {...base.pages, ...queued.pages, ...edited};
        final cachedOnChanged = strategy.digestsOfRowsAmong(changedPages);
        if (await _checkedPages(strategy, cachedOnChanged) case StorageFailed(
          :final failure,
        )) {
          asBefore();
          return NotSaved(failure);
        }
        bool onChanged(StrategyOp op, Iterable<String> pages) => [
          ...pages,
          ?next.shown.rows[targetOf(op)]?.page,
          ..._cachedPages(strategy, targetOf(op)),
        ].any(changedPages.contains);
        final changedRows = {
          ...base.rows,
          for (final entry in next.entries)
            if (entry is PendingOp && onChanged(entry.op, pagesOf(entry)))
              targetOf(entry.op),
          for (final work in next.landed)
            if (onChanged(work.op, pagesNeeded(work.op))) targetOf(work.op),
        };
        final now = _cloudNow();
        final StrategySummary? kept;
        switch (await _keptSummary(
          cloud,
          header,
          next,
          changedRows,
          changedPages,
          previous,
          owner,
          now,
        )) {
          case StorageFailed(:final failure):
            asBefore();
            return NotSaved(failure);
          case Done(:final value):
            kept = value;
        }
        if (kept != null && !shownTakesChecked) {
          summary = kept;
        } else {
          final counting = storeWork._drawing;
          final loadedRows = <Target, Iterable<String>>{
            for (final digest in cachedOnChanged)
              if (strategy.loadedPage(digest) case final loaded?) ...{
                for (final MapEntry(key: id, value: row)
                    in loaded.elements.entries)
                  ElementTarget(row.publicId): strategy.pagesOfElementAt(id),
                for (final MapEntry(key: id, value: row)
                    in loaded.lineupGroups.entries)
                  LineupTarget(row.publicId): strategy.pagesOfLineupGroupAt(id),
              },
          };
          final touched = {
            ...pagesToRecount(
              changedPages,
              before: (cloud.header, pagesBefore, cloud.queue.current),
              now: (header, strategy.pages, next),
            ),
            for (final MapEntry(key: target, value: pages)
                in loadedRows.entries) ...{
              for (final digest in pages) ?strategy.pageIdOf(digest),
              ...pagesShowing(next, target),
            },
            for (final target in changedRows)
              if (!loadedRows.containsKey(target))
                ..._pagesShowingRow(strategy, next, target),
          };
          final StrategyRowSet rows;
          switch (await _visibleFor(
            strategy,
            header,
            next,
            SomePages(touched),
          )) {
            case StorageFailed(:final failure):
              asBefore();
              return NotSaved(failure);
            case Done(:final value):
              rows = value;
          }
          final missing = [
            for (final page in rows.pages)
              if (!touched.contains(page.publicId) &&
                  !previous.tallies.containsKey(page.publicId))
                page.publicId,
          ];
          var all = rows;
          if (missing.isNotEmpty) {
            switch (await _visibleFor(
              strategy,
              header,
              next,
              SomePages({...touched, ...missing}),
            )) {
              case StorageFailed(:final failure):
                asBefore();
                return NotSaved(failure);
              case Done(:final value):
                all = value;
            }
          }
          final counted = StrategySummary.of(
            strategy: all.strategy,
            pages: all.pages,
            settings: all.settings,
            tallies: {
              for (final page in all.pages)
                page.publicId:
                    touched.contains(page.publicId) ||
                        missing.contains(page.publicId)
                    ? _tallyOn(strategy, all, page.publicId)
                    : previous.tallies[page.publicId]!,
            },
            elsewhere: strategy.elsewhere,
            sync: _syncOf(owner, next, now),
          );
          if (kept != null) {
            storeWork._onlyChecked(counting);
            keptChecks.summaries++;
          }
          if (kept != null && kept != counted) {
            throw StateError(
              'the summary kept by changed rows differs from counting every '
              'touched page again: ${canonicalJson(kept.toJson())} against '
              '${canonicalJson(counted.toJson())}',
            );
          }
          summary = counted;
        }
      }
      final numbers = _higher(_numbers, _numbersOf(next));
      final writes = [
        ...base.writes,
        ...queued.writes,
        ..._resultWrites(area, disk, shown),
        ..._picturesWrites(area, disk, results),
        if (_numbersRow != _NumbersRowRead(numbers)) _PutNumbers(numbers),
        if (summary != previous || _unsaved.contains(digest))
          _PutSummary(digest, summary),
      ];
      _numbers = numbers;
      if (writes.isEmpty) {
        cloud.queue.current = next;
        _sessions[digest] = (session: next.session, shown: next.shown);
        return Saved(take(summary));
      }
      for (final write in writes) {
        switch (write) {
          case _PutRow():
            storeWork.rowsWritten++;
          case _PutGroup(:final text):
            storeWork.groupsWritten++;
            storeWork.groupCharsWritten += text.length;
          case _:
            break;
        }
      }
      final result = await _commit<T, CommitRefusal>(writes, () {
        _written(disk, owner, next, shown, role, results);
        cloud.queue.current = next;
        _sessions[digest] = (session: next.session, shown: next.shown);
        _summaries[digest] = summary;
        _unsaved.remove(digest);
        _numbersRow = _NumbersRowRead(numbers);
        return take(summary);
      });
      switch (result) {
        case Saved() || NothingToSave():
          break;
        case NotSaved() || Refused():
          asBefore();
        case SaveInDoubt():
          _forgetCloud(digest);
      }
      return result;
    } catch (_) {
      asBefore();
      rethrow;
    }
  }

  Set<String> _ownPages(
    LoadedStrategy strategy,
    CloudQueue queue,
    StrategyOp op,
  ) => {
    ...pagesNeeded(op),
    ..._pagesShowingRow(strategy, queue, targetOf(op)),
    for (final entry in queue.entries)
      if (entry is PendingOp && targetOf(entry.op) == targetOf(op))
        ...pagesOf(entry),
  };

  Set<String> _pagesOfAll(
    LoadedStrategy strategy,
    CloudQueue queue,
    List<StrategyOp> asked,
  ) => {for (final op in asked) ..._ownPages(strategy, queue, op)};

  Future<Stored<StrategyRowSet>> _rowsFor(
    _CloudReady cloud,
    CloudQueue queue,
    List<StrategyOp> asked,
    Set<String> pages,
  ) => asked.every(_itemOp) && !_copiesAPage(queue)
      ? _drawnRows(cloud.strategy, cloud.header, queue, {
          for (final op in asked) targetOf(op),
        })
      : _visibleFor(cloud.strategy, cloud.header, queue, SomePages(pages));

  Future<AnsweredBatch> _commitOfAnotherLife(
    _CloudReady cloud,
    CloudQueue start,
    List<StrategyOp> asked,
    int? madeOn,
    DateTime now,
  ) async {
    var queue = start;
    final alreadyHeld = <String>{};
    for (final op in asked) {
      switch (transition(
        queue,
        EditOfAnotherLife(editOfAnotherLife(op), madeOn: madeOn),
        now: now,
      )) {
        case NotApplicable(why: AlreadyHeld()):
          alreadyHeld.add(op.opId);
        case NotApplicable(:final why):
          return Refused(QueueRefusal(why));
        case Stepped(queue: final stepped):
          queue = stepped;
      }
    }
    if (alreadyHeld.length == asked.length) {
      return switch (await _rowsFor(
        cloud,
        start,
        asked,
        _pagesOfAll(cloud.strategy, start, asked),
      )) {
        StorageFailed(:final failure) => NotSaved(failure),
        Done(value: final rows) => Saved([
          for (final op in asked)
            ChangeAlreadyStored(op.opId, rowAt(rows, targetOf(op))),
        ]),
      };
    }
    StrategySummary? summaryAfter;
    final result = await _finishCloud(cloud, queue, const [], const {}, (
      summary,
    ) {
      summaryAfter = summary;
      return const <ChangeAnswer>[];
    });
    if ((result, summaryAfter) case (Saved(), final summary?)) {
      _emit(
        StrategyRefreshed(
          strategyPublicId: cloud.header.publicId,
          summary: summary,
        ),
      );
    }
    return switch (result) {
      Saved() => Refused(
        EditOfAReplacedStrategy(cloud.header.publicId, [
          for (final op in asked) op.opId,
        ]),
      ),
      NothingToSave() => const NothingToSave(),
      Refused(:final reason) => Refused(reason),
      NotSaved(:final failure) => NotSaved(failure),
      SaveInDoubt(:final failure) => SaveInDoubt(failure),
    };
  }

  Future<AnsweredBatch> _commitCloud(
    _CloudReady cloud,
    List<StrategyOp> asked, {
    required int? madeOn,
    required HowMade? made,
  }) async {
    final strategy = cloud.strategy;
    final now = _cloudNow();
    var queue = cloud.queue.current.raisedTo(
      nextAttempt: _numbers.nextAttempt,
      nextSession: _numbers.nextSession,
    );
    if (queue.shown.strategy?.life case final recordLife?
        when recordLife != madeOn) {
      return _commitOfAnotherLife(cloud, queue, asked, madeOn, now);
    }
    final pages = _pagesOfAll(strategy, queue, asked);
    StrategyRowSet rows;
    switch (await _rowsFor(cloud, queue, asked, pages)) {
      case StorageFailed(:final failure):
        return NotSaved(failure);
      case Done(:final value):
        rows = value;
    }
    final Set<String> notAllDrawn;
    switch (await _copiedNotAllDrawn(cloud, queue, asked)) {
      case StorageFailed(:final failure):
        return NotSaved(failure);
      case Done(:final value):
        notAllDrawn = value;
    }
    for (final op in asked) {
      rows = restoringFrom(rows, op, queue.shown);
      switch (op) {
        case PageRestoreOp(:final pagePublicId)
            when rows.page(pagePublicId) == null:
          return Refused(RestoreNotTaken(pagePublicId));
        case PageSettingsPatchOp(:final pagePublicId)
            when rows.page(pagePublicId) is LivePage &&
                rows.settingsOf(pagePublicId) == null &&
                !contentKnown(queue, pagePublicId):
          return Refused(SettingsNeedContent(pagePublicId));
        case _:
          break;
      }
    }
    final madeAs = madeAsIn(queue.session.number, made);
    final pagesAsSeen = {
      for (final op in asked)
        if (op case PageDeleteOp(
          :final pagePublicId,
        ) when !queue.shown.content.containsKey(pagePublicId))
          if (rows.page(pagePublicId) case final page?)
            pagePublicId: seenPageOf(page, const ContentNeverRead()),
      ...?made?.pagesAsSeen,
    };
    final applied = <(StrategyOp, OpApplied)>[];
    final notWritten = <String, ChangeAnswer>{};
    final edited = <String>{...pages};
    CommitRefusal? queued(Edit edit, RejectionReason? conflict) {
      switch (transition(
        queue,
        UserEdited(edit, madeOn: madeOn, madeAs: madeAs, conflict: conflict),
        now: now,
      )) {
        case NotApplicable(:final why):
          return QueueRefusal(why);
        case Stepped(queue: final stepped):
          queue = stepped;
          return null;
      }
    }

    for (final op in asked) {
      final StrategyOp form;
      switch (switch (made) {
        MadeByAnOlderBuild(:final sent) when sent.containsKey(op.opId) =>
          AppliedAs(op),
        _ => atCommit(
          rows,
          op,
          madeAs: madeAs,
          drawnLives: made?.drawnLives ?? const {},
        ),
      }) {
        case HeldForUser(:final reason):
          final edit = _editAt(rows, op, op, pagesAsSeen);
          if (edit == null) {
            return Refused(
              OpRefusal(
                const Rejected(RejectionReason.notFound),
                opId: op.opId,
              ),
            );
          }
          switch (queued(edit, reason)) {
            case QueueRefusal(why: AlreadyHeld()):
              notWritten[op.opId] = ChangeAlreadyStored(
                op.opId,
                rowAt(rows, targetOf(op)),
              );
            case final refusal?:
              return Refused(refusal);
            case null:
              edited.addAll(pagesNeeded(op));
              notWritten[op.opId] = ChangeHeldForUser(
                op.opId,
                reason,
                rowAt(rows, targetOf(op)),
              );
          }
          continue;
        case AppliedAs(op: final applying):
          form = applying;
      }
      final OpApplied result;
      switch (applyOp(rows, form)) {
        case OpUnchanged()
            when made is MadeByAnOlderBuild &&
                switch (rowAt(rows, targetOf(op))) {
                  null ||
                  DeletedElement() ||
                  DeletedLineupGroup() ||
                  TrashedPage() => true,
                  _ => false,
                }:
          const refusal = Rejected(RejectionReason.notFound);
          final edit = _editAt(rows, op, op, pagesAsSeen, pageOfOp: true);
          if (edit == null) return Refused(OpRefusal(refusal, opId: op.opId));
          if (queued(edit, null) case final refusal?) return Refused(refusal);
          edited.addAll(pagesNeeded(op));
          notWritten[op.opId] = ChangeLeftToServer(op.opId, refusal);
          continue;
        case OpUnchanged():
          notWritten[op.opId] = ChangeAlreadyStored(
            op.opId,
            rowAt(rows, targetOf(op)),
          );
          continue;
        case OpRefused(:final Rejected refusal) when made is MadeByAnOlderBuild:
          final edit = _editAt(rows, op, op, pagesAsSeen, pageOfOp: true);
          if (edit == null) return Refused(OpRefusal(refusal, opId: op.opId));
          if (queued(edit, null) case final refusal?) return Refused(refusal);
          edited.addAll(pagesNeeded(op));
          notWritten[op.opId] = ChangeLeftToServer(op.opId, refusal);
          continue;
        case OpRefused(:final refusal):
          final stop = switch (op) {
            PageAddOp(copyContentFromPagePublicId: final source?) => _copyStop(
              rows,
              source,
            ),
            _ => null,
          };
          return Refused(stop ?? OpRefusal(refusal, opId: op.opId));
        case final OpApplied done:
          result = done;
      }
      final List<(StrategyOp, StrategyOp)> ops;
      switch (op) {
        case PageAddOp(copyContentFromPagePublicId: final source?)
            when !contentKnown(queue, source) || notAllDrawn.contains(source):
          return Refused(CopyNeedsContent(source));
        case PageAddOp(copyContentFromPagePublicId: final source?):
          if (_copyStop(rows, source) case final stop?) return Refused(stop);
          switch (expandCopy(rows, op)) {
            case CopyExpanded(ops: final expanded):
              ops = [for (final each in expanded) (each, each)];
            case CopyNotExpanded(result: OpRefused(:final refusal)):
              return Refused(OpRefusal(refusal, opId: op.opId));
            case CopyNotExpanded():
              continue;
          }
        case _:
          ops = [(op, form)];
      }
      var at = rows;
      for (final (each, form) in ops) {
        final edit = _editAt(at, each, form, pagesAsSeen);
        if (edit == null) {
          return Refused(
            OpRefusal(const Rejected(RejectionReason.notFound), opId: op.opId),
          );
        }
        if (queued(edit, null) case final refusal?) return Refused(refusal);
        if (applyOp(at, form) case final OpApplied done) {
          at = at.withRows(done.rows);
        }
        edited.addAll(pagesNeeded(each));
      }
      rows = rows.withRows(result.rows);
      applied.add((op, result));
    }
    if (made case MadeByAnOlderBuild(:final sent)) {
      for (final MapEntry(key: opId, value: event) in sent.entries) {
        if (queue.entry(opId) is! PendingOp) continue;
        switch (transition(queue, _atStoredPrecision(event), now: now)) {
          case NotApplicable(:final why):
            return Refused(QueueRefusal(why));
          case Stepped(queue: final stepped):
            queue = stepped;
        }
      }
    }
    final heldForUser = notWritten.values.whereType<ChangeHeldForUser>();
    final leftToServer = notWritten.values.whereType<ChangeLeftToServer>();
    if (applied.isEmpty && heldForUser.isEmpty && leftToServer.isEmpty) {
      return Saved([for (final op in asked) ?notWritten[op.opId]]);
    }
    StrategySummary? summaryAfter;
    final written = <String, Committed>{};
    final result = await _finishCloud(cloud, queue, const [], edited, (
      summary,
    ) {
      summaryAfter = summary;
      for (final (op, done) in applied) {
        written[op.opId] = Committed(
          change: StrategyEdited(
            strategyPublicId: cloud.header.publicId,
            opId: op.opId,
            writes: done.writes,
            removed: const [],
            summary: summary,
          ),
          undo: done.undo,
        );
      }
      return List<ChangeAnswer>.unmodifiable([
        for (final op in asked)
          if (written[op.opId] case final committed?)
            ChangeWritten(committed)
          else
            ?notWritten[op.opId],
      ]);
    });
    if (result case Saved()) {
      for (final each in written.values) {
        _emit(each.change);
      }
      if (summaryAfter case final summary?
          when heldForUser.isNotEmpty || leftToServer.isNotEmpty) {
        _emit(
          StrategyRefreshed(
            strategyPublicId: cloud.header.publicId,
            summary: summary,
          ),
        );
      }
    }
    return result;
  }

  Edit? _editAt(
    StrategyRows at,
    StrategyOp each,
    StrategyOp form,
    Map<String, SeenPage> pagesAsSeen, {
    bool pageOfOp = false,
  }) {
    final rowPage = switch (each) {
      ElementPatchOp(:final elementPublicId, :final pagePublicId) =>
        at.element(elementPublicId)?.pagePublicId ??
            (pageOfOp ? pagePublicId : null),
      LineupGroupPatchOp(:final lineupPublicId, :final pagePublicId) =>
        at.lineupGroup(lineupPublicId)?.pagePublicId ??
            (pageOfOp ? pagePublicId : null),
      _ => null,
    };
    final authored = authoredFor(at, form);
    EditMaking made(StrategyOp op) =>
        editOf(op, authored: authored, rowPage: rowPage);
    return switch ((each, made(each))) {
      (final PageDeleteOp delete, _) => PageDeleteEdit(
        delete,
        pagesAsSeen[delete.pagePublicId] ?? seenPageIn(at, delete.pagePublicId),
        authored,
      ),
      (_, EditMade(:final edit)) => edit,
      (_, NeedsFieldBase()) => switch (made(withFieldBase(at, each))) {
        EditMade(:final edit) => edit,
        _ => null,
      },
      _ => null,
    };
  }

  CommitRefusal? _anotherAccount(
    String strategyPublicId,
    CloudOwner owner,
    Account asking,
  ) => switch (owner) {
    OwnedBy(:final account) when account != asking => WorkOfAnotherAccount(
      strategyPublicId,
      owner,
    ),
    _ => null,
  };

  CommitRefusal? _anotherAccountOpened(
    String strategyPublicId,
    _CloudOpen open,
    Account asking,
  ) => switch (open) {
    _CloudReady(:final queue) => _anotherAccount(
      strategyPublicId,
      OwnedBy(queue.owner),
      asking,
    ),
    _CloudHeld(:final owner) => _anotherAccount(
      strategyPublicId,
      owner,
      asking,
    ),
    _CloudRefused() || _CloudUnread() => null,
  };

  Future<RecordResult> _recordCloud(
    Account asking,
    String strategyPublicId,
    List<QueueEvent> events,
  ) async {
    final open = await _openCloud(strategyPublicId);
    if (_anotherAccountOpened(strategyPublicId, open, asking)
        case final refusal?) {
      return Refused(refusal);
    }
    if (open is! _CloudRefused && open is! _CloudUnread) {
      if (_unfitResult(strategyPublicId, events) case final refusal?) {
        return Refused(refusal);
      }
    }
    final _CloudReady cloud;
    switch (open) {
      case _CloudRefused(:final refusal):
        return Refused(refusal);
      case _CloudHeld(:final rows):
        return Refused(QueueHeld(rows));
      case _CloudUnread(:final failure):
        return NotSaved(failure);
      case final _CloudReady ready:
        cloud = ready;
    }
    try {
      return await _recordOn(cloud, events);
    } on _RowsDisagree catch (disagreement) {
      return Refused(disagreement.refusal);
    }
  }

  Future<AnsweredBatch> _commitRefusingOnDisagreement(
    _CloudReady cloud,
    List<StrategyOp> asked, {
    required int? madeOn,
    required HowMade? made,
  }) async {
    try {
      return await _commitCloud(cloud, asked, madeOn: madeOn, made: made);
    } on _RowsDisagree catch (disagreement) {
      return Refused(disagreement.refusal);
    }
  }

  Future<_Rebuilt> _cloudRebuilt(
    LoadedStrategy strategy,
    ReadableStrategy header,
    _LoadedQueue queue,
  ) async {
    if (_refusedThisSession[strategy.digest] case final refusal?) {
      return _RebuildRefused(refusal, strategy.header);
    }
    try {
      return switch (await _cloudSummaryAll(
        strategy,
        header,
        queue.owner,
        queue.current,
      )) {
        Done(:final value) => _RebuiltSummary(value),
        StorageFailed(:final failure) => _RebuildNotRead(failure),
      };
    } on _RowsDisagree catch (disagreement) {
      return _RebuildRefused(disagreement.refusal, strategy.header);
    }
  }

  Future<RecordResult> _recordOn(
    _CloudReady cloud,
    List<QueueEvent> events,
  ) async {
    final strategyPublicId = cloud.header.publicId;
    if (_unfitResult(strategyPublicId, events) case final refusal?) {
      return Refused(refusal);
    }
    final now = _cloudNow();
    final outcomes = <ReportOutcome>[];
    final decisions = <RowDecision>[];
    final taken = _Taken();
    final stored = cloud.queue.current;
    var queue = recordExpiries(
      stored.raisedTo(
        nextAttempt: _numbers.nextAttempt,
        nextSession: _numbers.nextSession,
      ),
      now,
    );
    for (final event
        in events
            .map(_atStoredPrecision)
            .map((event) => _trashInPlace(strategyPublicId, event))) {
      if (event is UserEdited) {
        outcomes.add(const EditsGoThroughCommit());
        continue;
      }
      final QueueEvent asked;
      switch (event) {
        case final UserKeptMine kept:
          switch (await _keptOverBase(cloud, queue, decisions, kept, now)) {
            case StorageFailed(:final failure):
              return NotSaved(failure);
            case Done(value: _KeepRefused(:final why)):
              outcomes.add(ReportNotApplicable(why));
              continue;
            case Done(value: _KeepAsked(:final kept)):
              asked = kept;
          }
        case _:
          asked = event;
      }
      final Step step;
      try {
        step = transition(queue, asked, now: now);
      } on TakesDiffer catch (differs) {
        final page = differs.differingPage;
        if (page == null) rethrow;
        final reason =
            'a result for page $page carries other contents than this run '
            'digested at the same version';
        throw _RowsDisagree(_refuse(cloud.strategy, reason));
      }
      queue = step.queue;
      switch (step) {
        case NotApplicable(:final why, :final effects):
          outcomes.add(ReportNotApplicable(why, effects: effects));
        case Stepped(:final effects, decisions: final made, :final tookResult):
          decisions.addAll(made);
          outcomes.add(ReportApplied(effects));
          final left = {
            for (final decision in made)
              if (decision case PageLeft(:final page)) page,
          };
          left.forEach(taken.pageLeft);
          switch (event) {
            case BaseArrived(base: HeaderRead(:final role)) when tookResult:
              taken.role = role;
            case BaseArrived(base: PageRead(:final page, :final pictures))
                when tookResult && !left.contains(page.publicId):
              taken.pictures[digestOf(page.publicId)] = StoredPictures(
                page.publicId,
                pictures,
              );
            case _:
              break;
          }
      }
    }
    final queueChanged = !identical(queue, stored) || decisions.isNotEmpty;
    final listed = _summaries[cloud.strategy.digest];
    final result = await _finishCloud(
      cloud,
      queue,
      decisions,
      const {},
      (summary) => Recorded(outcomes: outcomes, summary: summary),
      taken: taken,
    );
    if (result case Saved(
      :final value,
    ) when queueChanged || value.summary != listed) {
      _emit(
        StrategyRefreshed(
          strategyPublicId: strategyPublicId,
          summary: value.summary,
        ),
      );
    }
    return result;
  }

  Future<Stored<_KeepAnswer>> _keptOverBase(
    _CloudReady cloud,
    CloudQueue queue,
    List<RowDecision> decidedEarlier,
    UserKeptMine kept,
    DateTime now,
  ) async {
    if (keepMineRefusal(queue, kept.opId, kept.replacement, now)
        case final why?) {
      return Done(_KeepRefused(why));
    }
    final entry = queue.entry(kept.opId)! as PendingOp;
    final replacement = withoutFieldBase(kept.replacement);
    final Row? base;
    switch (await _baseRowOf(
      cloud,
      decidedEarlier,
      checkTargetOf(replacement),
    )) {
      case StorageFailed(:final failure):
        return StorageFailed(failure);
      case Done(:final value):
        base = value;
    }
    final held = base == null ? null : versionOfRow(base);
    final named = switch (entry.refusal) {
      RefusedWith(
        refusal: RejectedByServer(
          current: ServerSnapshot(:final revision, :final life),
        ),
      ) =>
        Version(revision, life: life),
      _ => null,
    };
    if (named != null && (held == null || held < named)) {
      return Done(
        _KeepRefused(
          held == null && readSinceRefusal(queue, entry)
              ? RowGone(kept.opId, held: null)
              : RowNotReadYet(kept.opId, named: named, held: held),
        ),
      );
    }
    switch (_keepRefusedOver(kept.opId, replacement, base, held)) {
      case RowGone(held: null) when !readSinceRefusal(queue, entry):
        return Done(
          _KeepRefused(RowNotReadYet(kept.opId, named: null, held: null)),
        );
      case final why?:
        return Done(_KeepRefused(why));
      case null:
        break;
    }
    if (kept.shownVersion != held) {
      return Done(
        _KeepRefused(
          RowChangedAgain(kept.opId, shown: kept.shownVersion, held: held),
        ),
      );
    }
    final over = switch ((held, expectedOf(replacement))) {
      (final held?, _?) => (
        op: rebased(replacement, held.revisionOnTheWire),
        authored: KeptOverServer(
          held.revisionOnTheWire,
          life: held.lifeOnTheWire,
        ),
      ),
      _ => (op: replacement, authored: kept.authored),
    };
    final filled = switch ((over.op, base)) {
      (
        ElementPatchOp(merge: _?) || LineupGroupPatchOp(merge: _?),
        final base?,
      ) =>
        withFieldBase(_rowsHolding(cloud, base), over.op),
      (final op, _) => op,
    };
    return Done(
      _KeepAsked(
        UserKeptMine(
          kept.opId,
          filled,
          authored: over.authored,
          shownVersion: kept.shownVersion,
        ),
      ),
    );
  }

  StrategyRowSet _rowsHolding(_CloudReady cloud, Row base) => StrategyRowSet(
    strategy: _baseHeader(cloud.strategy, cloud.header),
    pages: cloud.strategy.pages,
    settings: cloud.strategy.allSettings,
    elements: [if (base case final ElementRow row) row],
    lineupGroups: [if (base case final LineupGroupRow row) row],
  );

  Future<Stored<Row?>> _baseRowOf(
    _CloudReady cloud,
    List<RowDecision> decidedEarlier,
    Target target,
  ) async {
    final strategy = cloud.strategy;
    if (await _checkedPages(strategy, switch (target) {
          ElementTarget(:final elementPublicId) => strategy.pagesOfElement(
            elementPublicId,
          ),
          LineupTarget(:final lineupPublicId) => strategy.pagesOfLineupGroup(
            lineupPublicId,
          ),
          _ => const <String>[],
        })
        case StorageFailed(:final failure)) {
      return StorageFailed(failure);
    }
    var row = switch (target) {
      StrategyTarget() => switch (strategy.header) {
        HeaderPlaced(:final row) => row,
        HeaderUnplaced() || HeaderAbsent() => null,
      },
      PageTarget(:final pagePublicId) => strategy.page(pagePublicId),
      SettingsTarget(:final pagePublicId) => strategy.settingsOf(pagePublicId),
      ElementTarget(:final elementPublicId) => strategy.element(
        elementPublicId,
      ),
      LineupTarget(:final lineupPublicId) => strategy.lineupGroup(
        lineupPublicId,
      ),
    };
    final key = switch (target) {
      StrategyTarget() => StrategyKey(cloud.header.publicId),
      PageTarget(:final pagePublicId) => PageKey(pagePublicId),
      SettingsTarget(:final pagePublicId) => PageSettingsKey(pagePublicId),
      ElementTarget() ||
      LineupTarget() => _keyOf(target, cloud.header.publicId),
    };
    for (final decision in decidedEarlier) {
      row = switch (decision) {
        RowTaken(row: final taken) when taken.key == key => taken,
        ItemLeft(target: final left, :final page)
            when left == target && _pageHolding(row) == page =>
          null,
        PageLeft(:final page) when _pageHolding(row) == page => null,
        SettingsLeft(:final page) when key == PageSettingsKey(page) => null,
        _ => row,
      };
    }
    return Done(row);
  }

  String? _disagreement(
    LoadedStrategy strategy,
    Shown shown, {
    required bool membership,
    required Iterable<String> pages,
  }) {
    String? item(Target target) => switch (target) {
      ElementTarget(:final elementPublicId) => elementPublicId,
      LineupTarget(:final lineupPublicId) => lineupPublicId,
      _ => null,
    };
    if (membership) {
      if ((shown.strategy, strategy.header) case (
        final held?,
        HeaderPlaced(row: final ReadableStrategy stored),
      ) when held.version != versionOfRow(stored)) {
        return 'the strategy row is at ${versionOfRow(stored)} here and at '
            '${held.version} in the queue';
      }
      if (strategy.unplaced.isNotEmpty) {
        return 'a page or settings row is damaged here';
      }
      final live = {
        for (final row in strategy.pages)
          if (lifeOfRow(row) == Life.live) row.publicId: versionOfRow(row),
      };
      for (final MapEntry(key: page, value: row) in shown.pages.entries) {
        if (!live.containsKey(page)) {
          return 'page $page is live in the queue and not here';
        }
        if (live[page] != row.version) {
          return 'page $page is at ${live[page]} here and at ${row.version} '
              'in the queue';
        }
      }
      for (final page in live.keys) {
        if (!shown.pages.containsKey(page)) {
          return 'page $page is live here and not in the queue';
        }
      }
      final settings = {
        for (final row in strategy.allSettings)
          row.pagePublicId: versionOfRow(row),
      };
      if (settings.length != shown.settings.length) {
        return 'the settings held here are not the ones the queue holds';
      }
      for (final MapEntry(key: page, value: row) in shown.settings.entries) {
        if (!settings.containsKey(page) || settings[page] != row.version) {
          return 'the settings of page $page are at ${settings[page]} here '
              'and at ${row.version} in the queue';
        }
      }
      final pageDigests = <String, String>{};
      final named = <(bool, String), String>{};
      for (final MapEntry(key: target, value: row) in shown.rows.entries) {
        if (item(target) case final id?) {
          named[(target is LineupTarget, digestOf(id))] =
              pageDigests[row.page] ??= digestOf(row.page);
        }
      }
      for (final (lineup, index) in [
        (false, strategy.elementIndex),
        (true, strategy.lineupIndex),
      ]) {
        for (final MapEntry(key: digest, value: on) in index.entries) {
          if (on.isEmpty) continue;
          final expected = named[(lineup, digest)];
          if (expected == null) {
            return 'an item is held here that the queue does not hold';
          }
          if (on.length != 1 || on.single != expected) {
            return 'an item is held here on another page than in the queue, '
                'or on more than one';
          }
          if (!strategy.hasPageRow(expected)) {
            return 'an item is held on a page with no page row here';
          }
        }
      }
      for (final (lineup, digest) in named.keys) {
        final index = lineup ? strategy.lineupIndex : strategy.elementIndex;
        if (index[digest]?.isNotEmpty != true) {
          return 'the queue holds an item that has no copy here';
        }
      }
    }
    for (final digest in pages) {
      final page = strategy.pageIdOf(digest);
      final loaded = strategy.loadedPage(digest);
      if (page == null || loaded == null) continue;
      if (_pageDisagreement(page, loaded, shown) case final reason?) {
        return reason;
      }
    }
    return null;
  }

  static String? _pageDisagreement(
    String page,
    LoadedPage loaded,
    Shown shown,
  ) {
    if (loaded.unplaced.isNotEmpty) {
      return 'a row on page $page is damaged here';
    }
    for (final row in <Row>[
      ...loaded.elements.values,
      ...loaded.lineupGroups.values,
    ]) {
      final target = switch (row) {
        ElementRow(:final publicId) => ElementTarget(publicId) as Target,
        LineupGroupRow(:final publicId) => LineupTarget(publicId),
        _ => throw StateError('only items are stored on a page'),
      };
      final held = shown.rows[target];
      if (held?.version != versionOfRow(row)) {
        return '$target is at ${versionOfRow(row)} here and at '
            '${held?.version} in the queue';
      }
      if (shownTakesChecked &&
          held != null &&
          held.digestedThisRun &&
          held.digest != rowDigest(row)) {
        return '$target holds other contents here than the queue holds';
      }
    }
    return null;
  }

  CloudStrategy _syncView(_LoadedQueue loaded) => CloudStrategy(
    owner: loaded.owner,
    queue: loaded.current,
    views: entryViews(loaded.current, _cloudNow()),
    tally: Tally.of(loaded.current, _cloudNow()),
    role: loaded.disk.role,
  );

  PageContentState _contentOf(_LoadedQueue loaded, String pagePublicId) {
    final stored = loaded.disk.pictures;
    final own = stored[digestOf(pagePublicId)];
    return switch ((
      loaded.current.shown.content.containsKey(pagePublicId),
      own,
    )) {
      (true, _?) || (false, _)
          when contentKnown(loaded.current, pagePublicId) =>
        ContentShown(
          pictures: {
            for (final digest in stored.keys.sorted())
              ...?stored[digest]?.pictures,
            ...?own?.pictures,
          },
        ),
      _ => const ContentNotRead(),
    };
  }

  Future<Reading<T>> _cloudReading<T>(
    LoadedStrategy loaded,
    String strategyPublicId,
    Future<Reading<T>> Function(_CloudOpen cloud) read,
  ) async {
    InUnreadableStrategy<T> refused(CommitRefusal refusal) =>
        InUnreadableStrategy(
          UnreadableStrategyListing(
            ref: StrategyRef(loaded.area),
            header: loaded.header,
            refused: refusal,
          ),
        );
    try {
      return switch (await _openCloud(strategyPublicId)) {
        final _CloudReady cloud => await read(cloud),
        final _CloudHeld cloud => await read(cloud),
        _CloudUnread(:final failure) => NotRead(failure),
        _CloudRefused(:final refusal) => refused(refusal),
      };
    } on _RowsDisagree catch (disagreement) {
      return refused(disagreement.refusal);
    }
  }

  Future<Reading<StrategyContent>> _readCloudStrategy(_CloudOpen cloud) =>
      switch (cloud) {
        _CloudReady(:final strategy, :final header, :final queue) =>
          _cloudStrategyContent(
            strategy,
            header,
            queue.current,
            _syncView(queue),
          ),
        _CloudHeld(:final strategy, :final header, :final rows, :final owner) =>
          _cloudStrategyContent(strategy, header, null, CloudHeld(owner, rows)),
        _CloudRefused() || _CloudUnread() => throw StateError('not open'),
      };

  Future<Reading<StrategyContent>> _cloudStrategyContent(
    LoadedStrategy strategy,
    ReadableStrategy header,
    CloudQueue? queue,
    StrategySync sync,
  ) async {
    final StrategyRowSet rows;
    switch (await _visibleFor(strategy, header, queue, SomePages(const []))) {
      case StorageFailed(:final failure):
        return NotRead(failure);
      case Done(:final value):
        rows = value;
    }
    return Found(
      StrategyContent(
        strategy: rows.strategy,
        pages: LibraryStore._ordered(rows.pages),
        settings: {for (final row in rows.settings) row.pagePublicId: row},
        unplaced: strategy.allUnplaced,
        foreignNames: strategy.foreignNames,
        sync: sync,
      ),
    );
  }

  Future<Reading<HeldOnPage>> _heldOnCloudPage(
    _CloudOpen cloud,
    String pagePublicId,
  ) async {
    final strategy = switch (cloud) {
      _CloudReady(:final strategy) => strategy,
      _CloudHeld() => null,
      _CloudRefused() || _CloudUnread() => throw StateError('not open'),
    };
    if (strategy == null) return Found(HeldOnPage.nothing);
    final digest = digestOf(pagePublicId);
    if (strategy.hasPageRow(digest)) {
      if (await _checkedPages(strategy, [digest]) case StorageFailed(
        :final failure,
      )) {
        return NotRead(failure);
      }
    }
    return Found(switch (strategy.loadedPage(digest)) {
      final loaded? => HeldOnPage(
        elements: {for (final row in loaded.elements.values) row.publicId: row},
        lineupGroups: {
          for (final row in loaded.lineupGroups.values) row.publicId: row,
        },
      ),
      null => HeldOnPage.nothing,
    });
  }

  Future<Reading<PageContent>> _readCloudPage(
    _CloudOpen cloud,
    String pagePublicId,
  ) => switch (cloud) {
    _CloudReady(:final strategy, :final header, :final queue) =>
      _cloudPageContent(
        strategy,
        header,
        queue.current,
        pagePublicId,
        sync: _syncView(queue),
        content: _contentOf(queue, pagePublicId),
      ),
    _CloudHeld(:final strategy, :final header, :final rows, :final owner) =>
      _cloudPageContent(
        strategy,
        header,
        null,
        pagePublicId,
        sync: CloudHeld(owner, rows),
        content: const ContentNotRead(),
      ),
    _CloudRefused() || _CloudUnread() => throw StateError('not open'),
  };

  Future<Reading<PageContent>> _cloudPageContent(
    LoadedStrategy strategy,
    ReadableStrategy header,
    CloudQueue? queue,
    String pagePublicId, {
    required StrategySync sync,
    required PageContentState content,
  }) async {
    final StrategyRowSet rows;
    switch (await _visibleFor(
      strategy,
      header,
      queue,
      SomePages([pagePublicId]),
    )) {
      case StorageFailed(:final failure):
        return NotRead(failure);
      case Done(:final value):
        rows = value;
    }
    final page = rows.page(pagePublicId);
    if (page == null) return const NotFound();
    _countedAsDrawn(strategy, rows, pagePublicId);
    final loaded = strategy.loadedPage(digestOf(pagePublicId));
    return Found(
      PageContent(
        strategyLife: header.createdAt.millisecondsSinceEpoch,
        page: page,
        settings: switch (rows.settingsOf(pagePublicId)) {
          final row? => SettingsStored(row),
          null => const NoSettingsStored(),
        },
        elements: rows.elementsOn(pagePublicId),
        lineupGroups: rows.lineupGroupsOn(pagePublicId),
        unknownKinds: loaded?.unknownKinds ?? const [],
        unplaced: loaded?.unplaced.values ?? const [],
        foreignNames: loaded?.foreignNames ?? const [],
        sync: sync,
        content: content,
      ),
    );
  }

  void _countedAsDrawn(
    LoadedStrategy strategy,
    StrategyRowSet rows,
    String pagePublicId,
  ) {
    final listed = _summaries[strategy.digest];
    if (listed == null) return;
    final drawn = _tallyOn(strategy, rows, pagePublicId);
    if ((listed.tallies[pagePublicId] ?? PageTally.empty) == drawn) return;
    final summary = StrategySummary.of(
      strategy: rows.strategy,
      pages: rows.pages,
      settings: rows.settings,
      tallies: {...listed.tallies, pagePublicId: drawn},
      elsewhere: strategy.elsewhere,
      sync: listed.sync,
    );
    _keepInMemory(strategy.digest, summary);
    _emit(
      StrategyRefreshed(strategyPublicId: summary.publicId, summary: summary),
    );
  }

  Future<bool> _noCloudAreaStored() async {
    final List<String> areas;
    switch (await _lease.areas(strategyAreaPrefix)) {
      case StorageFailed():
        return false;
      case Done(:final value):
        areas = value;
    }
    for (final area in areas) {
      switch (await _lease.keys(area, '')) {
        case StorageFailed():
          return false;
        case Done(:final value) when value.any(isCloudKey):
          return false;
        case Done():
          break;
      }
    }
    return true;
  }

  Future<Saving<StrategySummary, LibraryRefusal>> _addCloud(
    Account account,
    StampedRead<HeaderRead> header,
    List<StampedRead<PageRead>> pages,
  ) async {
    final ReadableStrategy strategyRow;
    switch (header.base.strategy) {
      case final ReadableStrategy row:
        strategyRow = row;
      case final UnreadableStrategy row:
        return Refused(UnreadableRowInTheWay(row));
    }
    final id = strategyRow.publicId;
    final digest = digestOf(id);
    final area = strategyArea(id);
    switch (await _lease.keys(area, '')) {
      case StorageFailed(:final failure):
        return NotSaved(failure);
      case Done(:final value) when value.isNotEmpty:
        return Refused(StrategyAlreadyInStore(id));
      case Done():
        break;
    }
    switch (_numbersRow) {
      case _NumbersRowUnreadable():
        return const Refused(NumbersUnreadable());
      case _NoNumbersRow():
        if (_summaries.values.any((summary) => summary.sync is! KeptHere) ||
            !await _noCloudAreaStored()) {
          return const Refused(NumbersUnreadable());
        }
      case _NumbersRowRead():
        break;
    }
    final strategy = LoadedStrategy(
      digest: digest,
      header: const HeaderAbsent('none of its rows are stored'),
      strategyId: id,
      pages: const {},
      settings: const {},
      unplaced: const {},
      names: const [CloudName()],
    )..entering = (page) => pageEnteringMemory?.call(digest, page);
    var queue = CloudQueue.start(build: _build).raisedTo(
      nextAttempt: _numbers.nextAttempt,
      nextSession: _numbers.nextSession,
    );
    final now = _cloudNow();
    queue = transition(
      queue,
      ConnectionReturned(header.point.generation),
      now: now,
    ).queue;
    final events = [
      for (final read in <StampedRead<ArrivedBase>>[header, ...pages])
        BaseArrived(
          read.base,
          session: queue.session.number,
          point: read.point,
        ),
    ];
    _forgetCloud(digest);
    _strategies[digest] = strategy;
    final loaded = _LoadedQueue(
      _OnDisk(
        entries: {},
        attempts: {},
        owner: null,
        facts: null,
        landed: {},
        groups: {},
        shown: Shown.nothing,
        role: const RoleUnknown(),
        pictures: {},
      ),
      queue,
      account,
    );
    _queues[digest] = loaded;
    final RecordResult result;
    _addingCloud = digest;
    try {
      result = await _recordOn(
        _CloudReady(strategy, strategyRow, loaded),
        events,
      );
    } on _RowsDisagree catch (disagreement) {
      _forgetCloud(digest);
      return Refused(disagreement.refusal);
    } finally {
      _addingCloud = null;
    }
    switch (result) {
      case Saved():
        _unreadable.remove(digest);
        _unchecked.remove(digest);
        _refusedThisSession.remove(digest);
      case _:
        _forgetCloud(digest);
    }
    return switch (result) {
      Saved(:final value) => Saved(value.summary),
      NothingToSave() => const NothingToSave(),
      NotSaved(:final failure) => NotSaved(failure),
      SaveInDoubt(:final failure) => SaveInDoubt(failure),
      Refused(reason: final LibraryRefusal reason) => Refused(reason),
      Refused(:final reason) => throw StateError('$reason on import'),
    };
  }

  Future<Saving<StrategySummary, CommitRefusal>> _discardHeld(
    Account account,
    String strategyPublicId,
  ) async {
    final digest = digestOf(strategyPublicId);
    final area = strategyArea(strategyPublicId);
    final List<String> keys;
    switch (await _lease.keys(area, '')) {
      case StorageFailed(:final failure):
        return NotSaved(failure);
      case Done(:final value):
        keys = value;
    }
    if (!keys.any(isCloudKey)) {
      return Refused(NotACloudStrategy(strategyPublicId));
    }
    final LoadedStrategy strategy;
    switch (await _strategyAt(digest)) {
      case Found(:final value):
        strategy = value;
      case NotFound():
        return Refused(NoSuchStrategy(strategyPublicId));
      case NotRead(:final failure):
        return NotSaved(failure);
      case InUnreadableStrategy(:final listing):
        return Refused(StrategyNotReadable(listing.ref));
    }
    final ReadableStrategy header;
    switch (strategy.header) {
      case HeaderPlaced(row: final ReadableStrategy row):
        header = row;
      case HeaderPlaced(row: final UnreadableStrategy row):
        return Refused(UnreadableRowInTheWay(row));
      case HeaderUnplaced() || HeaderAbsent():
        return Refused(StrategyNotReadable(StrategyRef(strategy.area)));
    }
    switch (await _queueOf(strategy)) {
      case _QueueNotRead(:final failure):
        return NotSaved(failure);
      case _QueueLoaded(:final queue):
        return Refused(
          _anotherAccount(strategyPublicId, OwnedBy(queue.owner), account) ??
              QueueNotHeld(strategyPublicId),
        );
      case _QueueHeld(:final owner):
        switch (owner) {
          case OwnedBy(account: final whose) when whose == account:
            break;
          case OwnedBy():
            return Refused(WorkOfAnotherAccount(strategyPublicId, owner));
          case OwnerUnreadable():
            return Refused(OwnerNotRead(strategyPublicId));
        }
    }
    final reset = CloudQueue(
      entries: const [],
      attempts: const {},
      landed: const [],
      nextAttempt: _numbers.nextAttempt,
      nextSession: _numbers.nextSession,
      shown: Shown.nothing.owingList(ResultAtOrAfter.anyResult),
      strategy: StrategyFacts.fresh,
      session: QueueSession(connected: false, build: _build, number: 0),
    );
    final summary =
        StrategySummary.of(
          strategy: header,
          pages: const [],
          settings: const [],
          tallies: const {},
          elsewhere: PageTally.empty,
        ).withSync(switch (_numbersHold) {
          final row? => _heldSync(OwnedBy(account), [row]),
          null => _syncOf(account, reset, _cloudNow()),
        });
    final storeArea = StrategyArea(digest);
    final listOwed = _groupText(shownToGroups(reset.shown)[const ListPiece()]!);
    final result = await _commit<StrategySummary, CommitRefusal>(
      [
        for (final key in keys)
          if (switch (readName(storeArea, key)) {
            CloudName() || HeaderReadName() => false,
            PageName() ||
            SettingsName() ||
            ElementName() ||
            LineupName() ||
            UnknownKindName() => true,
            _ => _queueName(key),
          })
            _DeleteName(area, key),
        _PutFacts(area, account, StrategyFacts.fresh),
        _PutGroup(area, const ListPiece(), listOwed),
        _PutSummary(digest, summary),
      ],
      () {
        _summaries[digest] = summary;
        _unsaved.remove(digest);
        _refusedThisSession.remove(digest);
        _sessions.remove(digest);
        return summary;
      },
    );
    _forgetCloud(digest);
    return result;
  }
}
