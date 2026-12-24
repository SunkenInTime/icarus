import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/src/cloud/op_facts.dart'
    show lifeOfRow, revisionOfRow, rowDigest;

final class Unchanged {
  const Unchanged(this.row);

  final Row row;

  @override
  bool operator ==(Object other) =>
      other is Unchanged && other.row.key == row.key && other.row == row;

  @override
  int get hashCode => Object.hash(Unchanged, row.key);

  @override
  String toString() => 'unchanged ${row.key}';
}

typedef ReferenceTake = ({Shown shown, List<Object> decisions});

ShownRow _rowOf(Row row, String page) => ShownRow(
  page: page,
  revision: revisionOfRow(row),
  life: createdAtOf(row),
  digest: rowDigest(row),
  digestedThisRun: true,
);

SeenPart? _partOf(Target target) => switch (target) {
  ElementTarget(:final elementPublicId) => SeenElement(elementPublicId),
  LineupTarget(:final lineupPublicId) => SeenLineupGroup(lineupPublicId),
  _ => null,
};

bool _isTrashed(PageRow page) => lifeOfRow(page) == Life.gone;

ReferenceTake referencePageTake(
  Shown shown,
  PageRead result, {
  required Arrival? arrival,
}) {
  final PageRead(page: pageRow, :elements, :lineupGroups) = result;
  final found = <Row>[...elements, ...lineupGroups];
  final paid = paidBy(shown.pageRead(pageRow.publicId), arrival, result);
  final reuse = shownTakesReuse;
  final page = pageRow.publicId;
  final heldLive = shown.pages[page];
  final heldPage = heldLive ?? shown.trashed[page];
  final pageTaken =
      !result.rowAwaitsList &&
      !shown.listIsNewerThan(arrival) &&
      replaces(heldPage, pageRow);
  final decisions = <Object>[
    pageTaken ? RowTaken(pageRow) : RowKept(pageRow, KeptBecause.heldIsNewer),
  ];
  final trashedNow = pageTaken
      ? _isTrashed(pageRow)
      : heldLive == null && heldPage != null;
  final next = {...shown.rows};
  final nextTombstones = {...shown.tombstones};
  final raised = {...shown.highest};
  final carried = <Target>{};
  final liveNow = <Target, bool>{};
  for (final row in found) {
    final target = switch (row) {
      ElementRow(:final publicId) => ElementTarget(publicId) as Target,
      LineupGroupRow(:final publicId) => LineupTarget(publicId),
      _ => throw StateError('only page content is read with a page'),
    };
    carried.add(target);
    if (shown.tombstones[target]?.keepsOut(row, arrival?.order) ?? false) {
      decisions.add(RowKept(row, KeptBecause.leftByANewerResult));
      continue;
    }
    final held = shown.rows[target];
    final seen = switch (held) {
      final held? when reuse && held.holdsDigestOf(row, page) => held,
      _ => _rowOf(row, page),
    };
    if (seen.version case final version?
        when raised[target] == null || version > raised[target]!) {
      raised[target] = version;
    }
    if (!replaces(held, row)) {
      decisions.add(RowKept(row, KeptBecause.heldIsNewer));
      continue;
    }
    decisions.addAll([
      if (held != null && held.page != page) ItemLeft(target, page: held.page),
      held == seen ? Unchanged(row) : RowTaken(row),
    ]);
    next[target] = seen;
    liveNow[target] = lifeOfRow(row) == Life.live;
    nextTombstones.remove(target);
  }
  for (final MapEntry(:key, :value) in shown.rows.entries) {
    if (value.page != page) continue;
    if (carried.contains(key)) continue;
    next.remove(key);
    decisions.add(ItemLeft(key, page: page));
    if (arrival != null) {
      nextTombstones[key] = Removed(arrival, held: value.version);
    }
  }
  decisions.add(UnreadableLeft(page, found));
  final before = shown.content[page] ?? const <SeenPart, String>{};
  final live = <SeenPart, String>{
    for (final MapEntry(:key, :value) in next.entries)
      if (value.page == page)
        if (_partOf(key) case final part?)
          if (liveNow[key] ?? before.containsKey(part)) part: value.digest,
  };
  return (
    shown: Shown(
      strategy: shown.strategy,
      confirmedStrategy: shown.confirmedStrategy,
      listTaken: shown.listTaken,
      pagesTaken: {...shown.pagesTaken, page: ?arrival?.order},
      listRefusedAt: shown.listRefusedAt,
      pagesRefusedAt: shown.pagesRefusedAt,
      leftAt: shown.leftAt,
      trashListed: shown.trashListed,
      trashAt: shown.trashAt,
      fence: shown.fence,
      listSeen: shown.listSeen,
      pagesSeen: {
        ...shown.pagesSeen,
        page: Seen(arrival, gone: trashedNow),
      },
      list: shown.list,
      pageReads: {
        ...shown.pageReads,
        page: paid ? const ReadThisSession() : shown.pageRead(page),
      },
      goneThisSession: {...shown.goneThisSession}..remove(page),
      highest: raised,
      pages: switch ((pageTaken, trashedNow)) {
        (true, true) => {...shown.pages}..remove(page),
        (true, false) => {...shown.pages, page: _rowOf(pageRow, page)},
        (false, _) => shown.pages,
      },
      trashed: switch ((pageTaken, trashedNow)) {
        (true, true) => {...shown.trashed, page: _rowOf(pageRow, page)},
        (true, false) => {...shown.trashed}..remove(page),
        (false, _) => shown.trashed,
      },
      tombstones: nextTombstones,
      settings: shown.settings,
      content: trashedNow
          ? ({...shown.content}..remove(page))
          : {...shown.content, page: live},
      rows: next,
    ),
    decisions: decisions,
  );
}

final class ReferenceChecks {
  int pageTakes = 0;
  int otherTakes = 0;
  int decisionsKept = 0;
  int unchangedDropped = 0;
  final problems = <String>[];

  void Function(Shown, ArrivedBase, Arrival?, Taken) get watch =>
      (before, result, arrival, taken) {
        if (result is! PageRead) {
          otherTakes++;
          return;
        }
        pageTakes++;
        final want = referencePageTake(before, result, arrival: arrival);
        if (taken.shown.withoutMarks() != want.shown) {
          problems.add(
            'page ${result.page.publicId}: the shown results differ from '
            'today\'s take',
          );
        }
        final kept = [
          for (final decision in want.decisions)
            if (decision is! Unchanged) decision,
        ];
        if (taken.decisions.length != kept.length ||
            [
              for (var at = 0; at < kept.length; at++)
                if (taken.decisions[at] != kept[at]) at,
            ].isNotEmpty) {
          problems.add(
            'page ${result.page.publicId}: decisions ${taken.decisions} '
            'where today\'s take, less its unchanged rows, made $kept',
          );
        }
        for (final decision in want.decisions.whereType<Unchanged>()) {
          final row = decision.row;
          final target = switch (row) {
            ElementRow(:final publicId) => ElementTarget(publicId) as Target,
            LineupGroupRow(:final publicId) => LineupTarget(publicId),
            _ => throw StateError('only items are unchanged'),
          };
          final held = before.rows[target];
          if (held == null ||
              held.page != result.page.publicId ||
              held.revision != revisionOfRow(row) ||
              held.life != createdAtOf(row)) {
            problems.add('$target was left alone but its row changed');
          }
        }
        decisionsKept += kept.length;
        unchangedDropped += want.decisions.whereType<Unchanged>().length;
      };
}
