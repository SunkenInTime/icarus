import '../apply.dart';
import '../ops.dart';
import '../outcome.dart';
import '../rows.dart';
import '../strategy_rows.dart';
import 'op_facts.dart';
import 'pending.dart';
import 'queue.dart';
import 'shown.dart';
import 'version.dart';

sealed class Pages {
  const Pages();
}

final class AllPages extends Pages {
  const AllPages();
}

final class SomePages extends Pages {
  SomePages(Iterable<String> pages) : pages = Set.unmodifiable(pages);

  final Set<String> pages;
}

Set<String> pagesToLoad(CloudQueue queue, Pages pages) => {
  ...entriesForPages(queue, switch (pages) {
    AllPages() => null,
    SomePages(:final pages) => pages,
  }).$2,
  if (pages case SomePages(:final pages))
    for (final work in queue.landed)
      if (pagesNeeded(work.op).any(pages.contains))
        ?queue.shown.rows[targetOf(work.op)]?.page,
};

Row? _visibleRow(StrategyRows rows, StrategyOp op) => switch (targetOf(op)) {
  StrategyTarget() => rows.strategy,
  PageTarget(:final pagePublicId) => rows.page(pagePublicId),
  SettingsTarget(:final pagePublicId) => rows.settingsOf(pagePublicId),
  ElementTarget(:final elementPublicId) => rows.element(elementPublicId),
  LineupTarget(:final lineupPublicId) => rows.lineupGroup(lineupPublicId),
};

int? _visibleRevision(StrategyRows rows, StrategyOp op) =>
    switch (_visibleRow(rows, op)) {
      final row? => revisionOfRow(row),
      null => null,
    };

Row? _checkedRow(StrategyRows rows, StrategyOp op) =>
    switch (checkTargetOf(op)) {
      StrategyTarget() => rows.strategy,
      _ => _visibleRow(rows, op),
    };

bool _ofTheRowsLife(StrategyRows rows, StrategyOp op, int? life) =>
    switch ((life, _checkedRow(rows, op))) {
      (final life?, final row?) => switch (createdAtOf(row)) {
        final born? => born == life,
        null => true,
      },
      _ => true,
    };

bool _drawn(CloudQueue queue, StrategyRows rows, PendingOp entry) =>
    switch ((entry.strategyLife, queue.shown.strategy?.life, entry.refusal)) {
      (final written?, final shown?, _) when written != shown => false,
      (_, _, ConflictedAtCommit()) => false,
      (_, _, RefusedWith(refusal: RejectedByServer())) => false,
      (_, _, RefusedWith()) when entry.op is PageRestoreOp => false,
      _ when _putBackWithoutItsItem(queue, rows, entry.op) => false,
      _ => _ofTheRowsLife(rows, entry.op, expectedLifeOf(entry)),
    };

bool _putBackWithoutItsItem(
  CloudQueue queue,
  StrategyRows rows,
  StrategyOp op,
) => _putBackOnAnUnreadPage(queue, op) && _visibleRow(rows, op) == null;

bool _putBackOnAnUnreadPage(CloudQueue queue, StrategyOp op) => switch (op) {
  ElementAddOp(expectedElementRevision: _?, :final pagePublicId) ||
  LineupGroupAddOp(
    expectedLineupRevision: _?,
    :final pagePublicId,
  ) => !contentKnown(queue, pagePublicId),
  _ => false,
};

typedef DrawnPages = (ReadableStrategy, Iterable<PageRow>, CloudQueue);

Set<String> pagesToRecount(
  Set<String> changed, {
  required DrawnPages before,
  required DrawnPages now,
}) {
  Set<String> live(DrawnPages drawn) {
    final (strategy, pages, queue) = drawn;
    final base = StrategyRowSet(
      strategy: strategy,
      pages: pages,
      settings: const [],
      elements: const [],
      lineupGroups: const [],
    );
    return {
      for (final page in visibleOver(base, queue, SomePages(const {})).pages)
        if (page is LivePage) page.publicId,
    };
  }

  final (was, are) = (live(before), live(now));
  final hiddenOrBack = {...was.difference(are), ...are.difference(was)};
  return changed.containsAll(hiddenOrBack)
      ? changed
      : {...changed, ...was, ...are};
}

bool contentKnown(CloudQueue queue, String pagePublicId) =>
    queue.shown.content.containsKey(pagePublicId) ||
    [
      for (final entry in queue.entries)
        if (entry case PendingOp(:final op)) op,
      for (final work in queue.landed) work.op,
    ].any((op) => op is PageAddOp && op.pagePublicId == pagePublicId);

StrategyRowSet restoringFrom(
  StrategyRowSet rows,
  StrategyOp op,
  Shown shown, {
  TrashedPage? recorded,
}) => switch (op) {
  PageRestoreOp(:final pagePublicId) when rows.page(pagePublicId) == null =>
    switch ((
      recorded,
      shown.trashListed.entries
          .where((page) => page.publicId == pagePublicId)
          .firstOrNull,
    )) {
      (final recorded?, final listed?) => rows.withRows([
        switch ((versionOfRow(recorded), versionOfRow(listed))) {
          (final mine?, final theirs?) when mine > theirs => recorded,
          _ => listed,
        },
      ]),
      (final recorded?, null) => rows.withRows([recorded]),
      (null, final listed?) => rows.withRows([listed]),
      (null, null) => rows,
    },
  _ => rows,
};

StrategyOp _drawnForm(PendingOp entry) =>
    switch ((entry.madeAs, entry.refusal)) {
      (MadeAs.live, NotRefused()) => withoutFieldBase(entry.op),
      _ => entry.op,
    };

List<ConfirmedTrashedPage> trashOffered(
  Shown shown,
  Iterable<PageRow> drawn,
  DateTime now,
) {
  final live = {
    for (final page in drawn)
      if (page is LivePage) page.publicId,
  };
  return [
    for (final page in shown.trashListed.entries)
      if (page.restorableAt(now) && !live.contains(page.publicId)) page,
  ];
}

bool _movedOnByAQueuedOp(
  CloudQueue queue,
  StrategyRows rows,
  LandedWork work,
) => entriesOnRows(queue, [targetOf(work.op)]).any(
  (entry) => switch (entry.scope) {
    Moving(:final to) =>
      rows.page(to) is LivePage && _drawn(queue, rows, entry),
    _ => false,
  },
);

StrategyRowSet visibleOver(
  StrategyRowSet base,
  CloudQueue queue,
  Pages pages, {
  List<PendingOp>? undrawn,
}) {
  var rows = base;
  ({StrategyRowSet rows, bool refused}) drawnOver(
    StrategyRowSet rows,
    StrategyOp op,
    TrashedPage? restoredRow,
  ) {
    final rebasedOp = switch ((expectedOf(op), _visibleRevision(rows, op))) {
      (_?, final revision?) => rebased(op, revision),
      _ => op,
    };
    final over = restoringFrom(
      rows,
      rebasedOp,
      queue.shown,
      recorded: restoredRow,
    );
    return switch (applyOp(over, rebasedOp)) {
      final OpApplied done => (rows: over.withRows(done.rows), refused: false),
      OpRefused() => (rows: rows, refused: true),
      _ => (rows: rows, refused: false),
    };
  }

  final (picked, _) = entriesForPages(queue, switch (pages) {
    AllPages() => null,
    SomePages(:final pages) => pages,
  });
  final followed = {
    for (final op in [
      for (final PendingOp(:op) in picked) op,
      for (final work in queue.landed)
        if (_visiblePage(work.op, pages)) work.op,
    ])
      if (targetOf(op) case final ElementTarget target)
        target
      else if (targetOf(op) case final LineupTarget target)
        target,
  };
  for (final work in queue.landed) {
    if ((_visiblePage(work.op, pages) ||
            _leaves(rows, work.op, pages) ||
            followed.contains(targetOf(work.op))) &&
        (!leftItsPage(queue.landed, work) ||
            _movedOnByAQueuedOp(queue, rows, work)) &&
        !_putBackWithoutItsItem(queue, rows, work.op) &&
        _ofTheRowsLife(rows, work.op, work.life)) {
      rows = _bornInLandedLife(
        _strategyAtLeast(
          drawnOver(
            _withMovedRow(rows, work.op, work.movedRow, work.revision),
            work.op,
            work.restoredRow,
          ).rows,
          work,
        ),
        work,
      );
    }
  }
  rows = _strategyAsShown(rows, queue.shown.strategyRevisionShown);
  final entries = switch (pages) {
    AllPages() => picked,
    SomePages(:final pages) => {
      for (final entry in picked) entry.place: entry,
      for (final entry in entriesOnRows(queue, {
        ...followed,
        for (final page in pages) ...[
          for (final row in rows.elementsOn(page)) ElementTarget(row.publicId),
          for (final row in rows.lineupGroupsOn(page))
            LineupTarget(row.publicId),
        ],
      }))
        entry.place: entry,
    }.values.toList()..sort((a, b) => a.place.compareTo(b.place)),
  };
  for (final entry in entries) {
    if (!_drawn(queue, rows, entry)) {
      if (entry.refusal is NotRefused) undrawn?.add(entry);
      continue;
    }
    final op = _drawnForm(entry);
    final (moved, restoredRow) = switch (entry.authored) {
      AuthoredRow(:final movedRow, :final restoredRow) => (
        movedRow,
        restoredRow,
      ),
      _ => (null, null),
    };
    final drawn = drawnOver(
      moved == null ? rows : _beforeMove(rows, op, moved),
      op,
      restoredRow,
    );
    if (drawn.refused) undrawn?.add(entry);
    rows = drawn.rows;
  }
  return rows;
}

bool drawsAllQueuedOn(StrategyRowSet base, CloudQueue queue, String page) {
  final undrawn = <PendingOp>[];
  visibleOver(base, queue, SomePages([page]), undrawn: undrawn);
  return !undrawn.any((entry) => pagesOf(entry).contains(page));
}

Set<String> pagesShowing(CloudQueue queue, Target target) => {
  ?queue.shown.rows[target]?.page,
  for (final entry in queue.entries)
    if (entry is PendingOp && targetOf(entry.op) == target) ...pagesOf(entry),
  for (final work in queue.landed)
    if (targetOf(work.op) == target) ...pagesNeeded(work.op),
};

bool _visiblePage(StrategyOp op, Pages pages) => switch (pages) {
  AllPages() => true,
  SomePages(:final pages) => switch (targetOf(op)) {
    StrategyTarget() || PageTarget() || SettingsTarget() => true,
    ElementTarget() || LineupTarget() => pagesNeeded(op).every(pages.contains),
  },
};

bool _leaves(StrategyRows rows, StrategyOp op, Pages pages) =>
    switch ((pages, targetOf(op))) {
      (SomePages(:final pages), ElementTarget(:final elementPublicId)) =>
        pages.contains(rows.element(elementPublicId)?.pagePublicId),
      (SomePages(:final pages), LineupTarget(:final lineupPublicId)) =>
        pages.contains(rows.lineupGroup(lineupPublicId)?.pagePublicId),
      _ => false,
    };

StrategyRowSet _strategyAsShown(StrategyRowSet rows, Version? shown) =>
    switch (shown) {
      final shown?
          when shown.lifeOnTheWire == createdAtOf(rows.strategy) &&
              rows.strategy.revision < shown.revisionOnTheWire =>
        rows.withRows([
          rows.strategy.rewritten(revision: shown.revisionOnTheWire),
        ]),
      _ => rows,
    };

StrategyRowSet _strategyAtLeast(StrategyRowSet rows, LandedWork work) =>
    switch (targetOf(work.op)) {
      StrategyTarget() when rows.strategy.revision < work.revision =>
        rows.withRows([rows.strategy.rewritten(revision: work.revision)]),
      _ => rows,
    };

StrategyRowSet _bornInLandedLife(StrategyRowSet rows, LandedWork work) {
  final row = switch (targetOf(work.op)) {
    ElementTarget(:final elementPublicId) => rows.element(elementPublicId),
    LineupTarget(:final lineupPublicId) => rows.lineupGroup(lineupPublicId),
    _ => null,
  };
  return switch ((row, work.life)) {
    (final row?, final life?) => rows.withRows([bornIn(row, life)]),
    _ => rows,
  };
}

StrategyRowSet _beforeMove(StrategyRowSet rows, StrategyOp op, Row moved) {
  final missing = switch (moved) {
    LiveElement(:final publicId) => rows.element(publicId) == null,
    LiveLineupGroup(:final publicId) => rows.lineupGroup(publicId) == null,
    _ => false,
  };
  if (!missing) return rows;
  final source = switch (moved) {
    LiveElement(:final pagePublicId) ||
    LiveLineupGroup(:final pagePublicId) => pagePublicId,
    _ => null,
  };
  if (source != null && rows.page(source) is LivePage) {
    return rows.withRows([moved]);
  }
  return _withMovedRow(rows, op, moved, (revisionOfRow(moved) ?? 0) + 1);
}

StrategyRowSet _withMovedRow(
  StrategyRowSet rows,
  StrategyOp op,
  Row? moved,
  int revision,
) => switch ((op, moved)) {
  (
    ElementPatchOp(
      :final elementPublicId,
      pagePublicId: final page?,
      :final payload,
      :final sortIndex,
    ),
    _,
  )
      when rows.element(elementPublicId) == null && rows.page(page) != null =>
    switch (payload ?? (moved is LiveElement ? moved.payload : null)) {
      final payload? => rows.withRows([
        LiveElement(
          publicId: elementPublicId,
          pagePublicId: page,
          payload: payload,
          sortIndex: sortIndex ?? (moved is LiveElement ? moved.sortIndex : 0),
          revision: revision,
        ),
      ]),
      null => rows,
    },
  (
    LineupGroupPatchOp(
      :final lineupPublicId,
      pagePublicId: final page?,
      :final payload,
      :final sortIndex,
    ),
    final LiveLineupGroup moved,
  )
      when rows.lineupGroup(lineupPublicId) == null &&
          rows.page(page) != null =>
    rows.withRows([
      LiveLineupGroup(
        publicId: lineupPublicId,
        strategyPublicId: moved.strategyPublicId,
        pagePublicId: page,
        payload: payload ?? moved.payload,
        sortIndex: sortIndex ?? moved.sortIndex,
        revision: revision,
      ),
    ]),
  _ => rows,
};
