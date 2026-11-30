import 'dart:async';

import 'package:icarus_library/icarus_library.dart';

sealed class HeldChoice {
  const HeldChoice();
}

final class ChoiceSaved extends HeldChoice {
  const ChoiceSaved(this.changes);

  final int changes;
}

final class NothingHeld extends HeldChoice {
  const NothingHeld();
}

final class ChoiceNotSaved extends HeldChoice {
  const ChoiceNotSaved(this.why);

  final String why;
}

final class ChoiceInDoubt extends HeldChoice {
  const ChoiceInDoubt();
}

HeldChoice choiceOf(RecordResult recorded, int changes) => switch (recorded) {
      Saved(:final value) => switch (_unexpected(value.outcomes)) {
          [] => ChoiceSaved(changes),
          final why => ChoiceNotSaved(why.join('; ')),
        },
      NothingToSave() => const NothingHeld(),
      Refused(:final reason) => ChoiceNotSaved('$reason'),
      NotSaved(:final failure) => ChoiceNotSaved('$failure'),
      SaveInDoubt() => const ChoiceInDoubt(),
    };

List<String> _unexpected(List<ReportOutcome> outcomes) {
  final removed = <String>{};
  final unexpected = <String>[];
  for (final outcome in outcomes) {
    switch (outcome) {
      case ReportApplied(:final effects):
        for (final effect in effects) {
          if (effect case OpRemoved(:final opId)) removed.add(opId);
        }
      case ReportNotApplicable(why: NoSuchOp(:final opId))
          when removed.contains(opId):
        break;
      case ReportNotApplicable(:final why):
        unexpected.add('$why');
      case EditsGoThroughCommit():
        unexpected.add('the store asked for a commit');
    }
  }
  return unexpected;
}

typedef HeldConflict = ({PendingOp entry, bool itemGone});

Future<List<HeldConflict>?> heldConflicts(
  LibraryStore store,
  String strategyId,
) async {
  final StrategyContent content;
  switch (await store.readStrategy(strategyId)) {
    case Found(:final value) when value.sync is CloudStrategy:
      content = value;
    case Found() || NotFound():
      return const [];
    case NotRead() || InUnreadableStrategy():
      return null;
  }
  final cloud = content.sync as CloudStrategy;
  final goneRows = <String>{};
  Future<void> readRows(String pageId) async {
    if (await store.readPage(strategyId, pageId)
        case Found(value: final PageContent page)) {
      for (final row in page.elements) {
        if (row case DeletedElement(:final publicId)) goneRows.add(publicId);
      }
      for (final row in page.lineupGroups) {
        if (row case DeletedLineupGroup(:final publicId)) {
          goneRows.add(publicId);
        }
      }
    }
  }

  final read = <String>{};
  final held = <HeldConflict>[];
  for (final entry in cloud.queue.entries) {
    if (entry is! PendingOp) continue;
    final conflict = switch (cloud.views[entry.id]?.state) {
      NeedsUser(
        reason: ChangedUnseen() ||
            ChangedSinceDrawn() ||
            RefusedByServer(refusal: RejectedByServer())
      ) =>
        true,
      _ => false,
    };
    if (!conflict) continue;
    for (final pageId in pagesNeeded(entry.op)) {
      if (read.add(pageId)) await readRows(pageId);
    }
    final pageGone = pagesNeeded(entry.op).any((pageId) => content.pages
        .any((page) => page.publicId == pageId && page is TrashedPage));
    final edits = switch (entry.op) {
      ElementAddOp() ||
      ElementDeleteOp() ||
      LineupGroupAddOp() ||
      LineupGroupDeleteOp() ||
      PageRestoreOp() =>
        false,
      _ => true,
    };
    held.add((
      entry: entry,
      itemGone: edits && (pageGone || goneRows.contains(_rowIdOf(entry.op))),
    ));
  }
  return held;
}

String? _rowIdOf(StrategyOp op) => switch (op) {
      ElementAddOp(:final elementPublicId) ||
      ElementPatchOp(:final elementPublicId) ||
      ElementDeleteOp(:final elementPublicId) ||
      ElementReorderOp(:final elementPublicId) =>
        elementPublicId,
      LineupGroupAddOp(:final lineupPublicId) ||
      LineupGroupPatchOp(:final lineupPublicId) ||
      LineupGroupDeleteOp(:final lineupPublicId) ||
      LineupGroupReorderOp(:final lineupPublicId) =>
        lineupPublicId,
      _ => null,
    };

Future<HeldChoice> discardMine(
  LibraryStore store,
  Account reader,
  String strategyId,
) async {
  final held = await heldConflicts(store, strategyId);
  if (held == null) return const ChoiceNotSaved('the store could not be read');
  if (held.isEmpty) return const NothingHeld();
  return choiceOf(
    await store.record(reader, strategyId, [
      for (final conflict in held) UserUsedCloud(conflict.entry.id),
    ]),
    held.length,
  );
}

Future<Set<String>?> undoBlockedRows(
  LibraryStore store,
  String strategyId,
) async {
  final CloudStrategy cloud;
  switch (await store.readStrategy(strategyId)) {
    case Found(value: StrategyContent(sync: final CloudStrategy found)):
      cloud = found;
    case Found() || NotFound():
      return const {};
    case NotRead() || InUnreadableStrategy():
      return null;
  }
  final blocked = <String>{};
  for (final entry in cloud.queue.entries) {
    if (entry is! PendingOp) continue;
    final row = _rowIdOf(entry.op);
    if (row == null) continue;
    if (cloud.views[entry.id]?.state
        case NeedsUser(
          reason: ChangedSinceDrawn() ||
              RefusedByServer(refusal: RejectedByServer())
        )) {
      blocked.addAll({row, ..._lineupPartsOf(entry.op)});
    }
  }
  return blocked;
}

Set<String> _lineupPartsOf(StrategyOp op) => switch (op) {
      LineupGroupAddOp() || LineupGroupPatchOp() => switch (op.toJson()) {
          {'payload': {'data': final Map<String, Object?> data}} => {
              for (final list in ['origins', 'landings', 'links'])
                if (data[list] case final List<Object?> parts)
                  for (final part in parts)
                    if (part case {'id': final String id}) id,
            },
          _ => const {},
        },
      _ => const {},
    };

Future<Set<String>?> pagesWithStoreWork(
  LibraryStore store,
  String strategyId,
) async =>
    switch (await store.readStrategy(strategyId)) {
      Found(value: StrategyContent(sync: CloudStrategy(:final queue))) => {
          for (final entry in queue.entries)
            if (entry case PendingOp(:final op) when op is! PageDeleteOp)
              ...pagesNeeded(op),
        },
      Found() || NotFound() => const {},
      NotRead() || InUnreadableStrategy() => null,
    };

Future<HeldChoice> discardPageWork(
  LibraryStore store,
  Account reader,
  String strategyId,
  String pageId,
) async {
  final cloud = switch (await store.readStrategy(strategyId)) {
    Found(value: StrategyContent(sync: final CloudStrategy cloud)) => cloud,
    _ => null,
  };
  if (cloud == null) return const ChoiceNotSaved('the strategy is not stored');
  final onPage = [
    for (final entry in cloud.queue.entries)
      if (entry case PendingOp(:final op) when pagesNeeded(op).contains(pageId))
        entry.id,
  ];
  if (onPage.isEmpty) return const NothingHeld();
  return choiceOf(
    await store.record(reader, strategyId, [
      for (final opId in onPage) UserDiscarded(opId),
    ]),
    onPage.length,
  );
}

final class Rerun {
  Rerun(this._run);

  final Future<void> Function() _run;
  Future<void>? _running;
  var _again = false;

  bool get running => _running != null;

  Future<void> get idle => _running ?? Future<void>.value();

  void call() {
    if (_running != null) {
      _again = true;
      return;
    }
    _running = _go();
  }

  Future<void> _go() async {
    try {
      do {
        _again = false;
        await _run();
      } while (_again);
    } finally {
      _running = null;
    }
  }
}

List<String> _pageBack(StrategyContent content) => switch (content.sync) {
      CloudStrategy(:final queue, :final views) => [
          for (final entry in queue.entries)
            if ((entry, views[entry.id]?.state)
                case (
                  final PendingOp pending,
                  NeedsUser(reason: RefusedAsPageDeleted()),
                )
                when pagesNeeded(pending.op).isNotEmpty &&
                    pagesNeeded(pending.op).every((pageId) => content.pages.any(
                        (page) =>
                            page.publicId == pageId && page is! TrashedPage)) &&
                    readSinceRefusal(queue, pending))
              pending.id,
        ],
      _ => const [],
    };

Future<int?> pageBackWork(LibraryStore store, String strategyId) async =>
    switch (await store.readStrategy(strategyId)) {
      Found(:final value) => _pageBack(value).length,
      NotFound() => 0,
      NotRead() || InUnreadableStrategy() => null,
    };

Future<HeldChoice> discardPageBack(
  LibraryStore store,
  Account reader,
  String strategyId,
) async {
  final content = switch (await store.readStrategy(strategyId)) {
    Found(value: final StrategyContent content)
        when content.sync is CloudStrategy =>
      content,
    _ => null,
  };
  if (content == null) {
    return const ChoiceNotSaved('the strategy is not stored');
  }
  final back = _pageBack(content);
  if (back.isEmpty) return const NothingHeld();
  return choiceOf(
    await store.record(reader, strategyId, [
      for (final opId in back) UserDiscarded(opId),
    ]),
    back.length,
  );
}
