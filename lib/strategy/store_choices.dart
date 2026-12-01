import 'dart:async';

import 'package:icarus_library/icarus_library.dart';
import 'package:uuid/uuid.dart';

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

({String? drawnOn, Set<String> all}) _pagesHeldOn(PendingOp entry) => (
      drawnOn: switch (entry.scope) {
        OnPage(:final pagePublicId) => pagePublicId,
        Moving(:final to) => to,
        StrategyWide() => null,
      },
      all: pagesOf(entry),
    );

typedef HeldConflict = ({PendingOp entry, bool itemGone});

Future<List<HeldConflict>?> heldConflicts(
  LibraryStore store,
  String strategyId,
) =>
    _held(store, strategyId, _conflict);

Future<Set<String>?> heldGone(LibraryStore store, String strategyId) async =>
    switch (await _held(store, strategyId, _offered)) {
      null => null,
      final held => {
          for (final row in held)
            if (row.itemGone) row.entry.id,
        },
    };

bool _conflict(UserReason reason) => switch (reason) {
      ChangedUnseen() ||
      ChangedSinceDrawn() ||
      RefusedByServer(refusal: RejectedByServer()) =>
        true,
      _ => false,
    };

bool _offered(UserReason reason) =>
    _conflict(reason) || reason is RefusedAsPageDeleted;

Future<List<HeldConflict>?> _held(
  LibraryStore store,
  String strategyId,
  bool Function(UserReason reason) counts,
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
    final state = cloud.views[entry.id]?.state;
    if (state is! NeedsUser || !counts(state.reason)) continue;
    for (final pageId in _pagesHeldOn(entry).all) {
      if (read.add(pageId)) await readRows(pageId);
    }
    final pageGone = _pagesHeldOn(entry).all.any((pageId) => content.pages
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
            if (entry case final PendingOp held when held.op is! PageDeleteOp)
              ..._pagesHeldOn(held).all,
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
      if (entry case final PendingOp held
          when _pagesHeldOn(held).all.contains(pageId))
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

List<String> _heldFromServer(CloudStrategy cloud, Account reader) =>
    switch (standingOf(cloud.queue)) {
      Standing.editAccessLost ||
      Standing.deletedOnServer when cloud.owner == reader =>
        [
          for (final entry in cloud.queue.entries)
            if (entry is PendingOp && cloud.views[entry.id]?.state is! Sending)
              entry.id,
        ],
      _ => const [],
    };

Future<int?> heldFromServer(
  LibraryStore store,
  Account reader,
  String strategyId,
) async =>
    switch (await store.readStrategy(strategyId)) {
      Found(value: StrategyContent(sync: final CloudStrategy cloud)) =>
        _heldFromServer(cloud, reader).length,
      Found(value: StrategyContent(sync: CloudHeld())) => null,
      Found(value: StrategyContent(sync: LocalStrategy())) || NotFound() => 0,
      NotRead() || InUnreadableStrategy() => null,
    };

Future<StrategyRole?> storedRoleOf(
  LibraryStore store,
  Account reader,
  String strategyId,
) async =>
    switch (await store.readStrategy(strategyId)) {
      Found(value: StrategyContent(sync: final CloudStrategy cloud)) =>
        cloud.roleOf(reader),
      Found() || NotFound() => const RoleUnknown(),
      NotRead() || InUnreadableStrategy() => null,
    };

Future<HeldChoice> giveUpHeldWork(
  LibraryStore store,
  Account reader,
  String strategyId, {
  required int? confirmed,
}) async {
  final CloudStrategy cloud;
  switch (await store.readStrategy(strategyId)) {
    case Found(value: StrategyContent(sync: final CloudStrategy found)):
      cloud = found;
    case Found(value: StrategyContent(sync: LocalStrategy())) || NotFound():
      return const NothingHeld();
    case Found(value: StrategyContent(sync: CloudHeld())) ||
          NotRead() ||
          InUnreadableStrategy():
      return const ChoiceNotSaved('the store could not be read');
  }
  final held = _heldFromServer(cloud, reader);
  if (held.isEmpty) {
    return cloud.owner == reader &&
            cloud.queue.entries.any((entry) => entry is PendingOp)
        ? const ChoiceNotSaved('work is waiting that the store does not hold')
        : const NothingHeld();
  }
  if (confirmed != null && held.length != confirmed) {
    return const ChoiceNotSaved('the held work is not what was confirmed');
  }
  return choiceOf(
    await store.record(reader, strategyId, [
      for (final opId in held) UserDiscarded(opId),
    ]),
    held.length,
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
                when _pagesHeldOn(pending).all.isNotEmpty &&
                    _pagesHeldOn(pending).all.every((pageId) => content.pages
                        .any((page) =>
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
  String strategyId, {
  required int confirmed,
}) async {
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
  if (back.length != confirmed) {
    return const ChoiceNotSaved('the page-back work is not what was confirmed');
  }
  return choiceOf(
    await store.record(reader, strategyId, [
      for (final opId in back) UserDiscarded(opId),
    ]),
    back.length,
  );
}

Future<HeldChoice> discardSetAside(
  LibraryStore store,
  Account reader,
  String strategyId, {
  required int confirmed,
}) async {
  final setAside = switch (await store.readStrategy(strategyId)) {
    Found(value: StrategyContent(sync: CloudStrategy(:final queue))) =>
      queue.strategy.setAside.count,
    _ => null,
  };
  if (setAside == null) {
    return const ChoiceNotSaved('the strategy is not stored');
  }
  if (setAside != confirmed) {
    return const ChoiceNotSaved('the set-aside work is not what was confirmed');
  }
  return choiceOf(
    await store.record(reader, strategyId, const [UserDiscardedReplaced()]),
    setAside,
  );
}

enum HeldKind { conflict, unsentConflict, pageBack }

typedef ConflictRow = ({
  String opId,
  String? pageId,
  bool onScreen,
  HeldKind kind,
  bool coveredByMine,
  Version? shown,
});

List<ConflictRow> conflictRowsAsDrawn(
  StrategyRead? drawn,
  String? activePageId,
) {
  if (drawn
      case StrategyContent(
        :final pages,
        sync: CloudStrategy(:final queue, :final views),
      )) {
    final entries = queue.entries.toList(growable: false);
    bool coveredAfter(int index, PendingOp held) => [
          for (final later in entries.skip(index + 1))
            if (later case final PendingOp mine
                when targetOf(mine.op) == targetOf(held.op) &&
                    views[mine.id]?.state is! NeedsUser)
              mine,
        ].isNotEmpty;
    bool live(String pageId) =>
        pages.any((page) => page.publicId == pageId && page is! TrashedPage);
    return [
      for (final (index, entry) in entries.indexed)
        if (entry case final PendingOp pending)
          if (views[pending.id]?.state case NeedsUser(:final reason)
              when switch (reason) {
                ChangedUnseen() ||
                ChangedSinceDrawn() ||
                RefusedByServer(refusal: RejectedByServer()) =>
                  true,
                RefusedAsPageDeleted() =>
                  _pagesHeldOn(pending).all.isNotEmpty &&
                      _pagesHeldOn(pending).all.every(live),
                _ => false,
              })
            (
              opId: pending.id,
              pageId: _pagesHeldOn(pending).drawnOn,
              onScreen: switch (_pagesHeldOn(pending).drawnOn) {
                null => true,
                final drawnOn => drawnOn == activePageId,
              },
              kind: switch (reason) {
                ChangedUnseen() => HeldKind.unsentConflict,
                RefusedAsPageDeleted() => HeldKind.pageBack,
                _ => HeldKind.conflict,
              },
              coveredByMine: coveredAfter(index, pending),
              shown: serverVersionAsDrawn(queue, targetOf(pending.op)),
            ),
    ];
  }
  return const [];
}

List<ConflictRow> keepableRows(
  List<ConflictRow> rows, {
  Set<String> gone = const {},
}) =>
    [
      for (final row in rows)
        if (row.onScreen && !row.coveredByMine && !gone.contains(row.opId)) row,
    ];

enum LastKeepAnswer { none, notYet, notYetOffline, changedAgain, gone }

final class KeepChoice {
  const KeepChoice(this.rows, {this.lastAnswer = LastKeepAnswer.none});

  final List<ConflictRow> rows;
  final LastKeepAnswer lastAnswer;

  bool get waitsForRead =>
      lastAnswer == LastKeepAnswer.notYet ||
      lastAnswer == LastKeepAnswer.notYetOffline;

  bool shows(List<ConflictRow> drawn) =>
      drawn.length == rows.length &&
      [
        for (final (index, row) in rows.indexed) row == drawn[index],
      ].every((same) => same);

  KeepChoice answered(KeepOutcome outcome, {required bool connected}) =>
      switch (outcome) {
        KeepNotYet() => KeepChoice(
            rows,
            lastAnswer: connected
                ? LastKeepAnswer.notYet
                : LastKeepAnswer.notYetOffline,
          ),
        KeepChangedAgain() =>
          KeepChoice(rows, lastAnswer: LastKeepAnswer.changedAgain),
        KeepGone() => KeepChoice(rows, lastAnswer: LastKeepAnswer.gone),
        Kept() || KeepNotSaved() || KeepOutOfScope() || KeepInDoubt() => this,
      };
}

enum KeepButton { none, putMineBack, sendMine }

enum KeepNote {
  itemGone,
  changedAgainAfter,
  someKeepable,
  onOtherPage,
  notYet,
  notYetOffline,
  changedAgain,
}

typedef KeepOffer = ({
  List<ConflictRow> rows,
  Set<HeldKind> kinds,
  KeepButton button,
  bool enabled,
  String? goToPage,
  List<KeepNote> notes,
});

KeepOffer keepOfferOf(KeepChoice choice, Set<String> gone) {
  final rows = choice.rows;
  final keepable = choice.lastAnswer == LastKeepAnswer.gone
      ? const <ConflictRow>[]
      : keepableRows(rows, gone: gone);
  final offScreen = rows.where((row) => !row.onScreen).firstOrNull;
  return (
    rows: keepable,
    kinds: {for (final row in keepable) row.kind},
    button: switch (keepable) {
      [] => KeepButton.none,
      _ when keepable.any((row) => row.kind == HeldKind.conflict) =>
        KeepButton.putMineBack,
      _ => KeepButton.sendMine,
    },
    enabled: !choice.waitsForRead,
    goToPage: offScreen?.pageId,
    notes: [
      if (rows.any((row) => gone.contains(row.opId)) ||
          choice.lastAnswer == LastKeepAnswer.gone)
        KeepNote.itemGone,
      if (rows.any((row) => row.onScreen && row.coveredByMine))
        KeepNote.changedAgainAfter,
      if (keepable.isNotEmpty && keepable.length < rows.length)
        KeepNote.someKeepable,
      if (offScreen != null) KeepNote.onOtherPage,
      ...switch (choice.lastAnswer) {
        LastKeepAnswer.notYet => [KeepNote.notYet],
        LastKeepAnswer.notYetOffline => [KeepNote.notYetOffline],
        LastKeepAnswer.changedAgain => [KeepNote.changedAgain],
        LastKeepAnswer.gone || LastKeepAnswer.none => const <KeepNote>[],
      },
    ],
  );
}

sealed class KeepOutcome {
  const KeepOutcome();
}

final class Kept extends KeepOutcome {
  const Kept();
}

final class KeepNotYet extends KeepOutcome {
  const KeepNotYet();
}

final class KeepChangedAgain extends KeepOutcome {
  const KeepChangedAgain();
}

final class KeepGone extends KeepOutcome {
  const KeepGone();
}

final class KeepNotSaved extends KeepOutcome {
  const KeepNotSaved(this.why);

  final String why;
}

final class KeepOutOfScope extends KeepOutcome {
  const KeepOutOfScope(this.why);

  final String why;
}

final class KeepInDoubt extends KeepOutcome {
  const KeepInDoubt();
}

Future<KeepOutcome> putMineBack(
  LibraryStore store,
  Account reader,
  String strategyId,
  List<ConflictRow> rows,
) async {
  final cloud = switch (await store.readStrategy(strategyId)) {
    Found(value: StrategyContent(sync: final CloudStrategy cloud)) => cloud,
    _ => null,
  };
  if (cloud == null) return const KeepNotSaved('the strategy is not stored');
  final events = <QueueEvent>[];
  for (final row in rows) {
    if (!row.onScreen) continue;
    final entry = cloud.queue.entry(row.opId);
    if (entry is! PendingOp) return const KeepChangedAgain();
    if (cloud.views[entry.id]?.state
        case NeedsUser(reason: RefusedAsPageDeleted())
        when !readSinceRefusal(cloud.queue, entry)) {
      return const KeepNotYet();
    }
    events.add(UserKeptMine(
      row.opId,
      renamed(entry.op, const Uuid().v4()),
      authored: const AuthoredNoRow(),
      shownVersion: row.shown,
    ));
  }
  if (events.isEmpty) return const KeepNotSaved('nothing held is on screen');
  return switch (await store.record(reader, strategyId, events)) {
    Saved(:final value) => _keepOutcomeOf([
        for (final outcome in value.outcomes)
          if (outcome case ReportNotApplicable(:final why)) why,
      ]),
    NothingToSave() => const KeepNotSaved('nothing to save'),
    Refused(:final reason) => KeepNotSaved('$reason'),
    NotSaved(:final failure) => KeepNotSaved('$failure'),
    SaveInDoubt() => const KeepInDoubt(),
  };
}

KeepOutcome _keepOutcomeOf(List<Inapplicable> why) {
  final outcomes = why.map(_keepOutcomeOfOne).toList();
  for (final first in [
    (KeepOutcome outcome) => outcome is KeepOutOfScope,
    (KeepOutcome outcome) => outcome is KeepGone,
    (KeepOutcome outcome) => outcome is KeepChangedAgain,
    (KeepOutcome outcome) => outcome is KeepNotYet,
    (KeepOutcome outcome) => outcome is KeepNotSaved,
  ]) {
    if (outcomes.where(first).firstOrNull case final outcome?) return outcome;
  }
  return const Kept();
}

KeepOutcome _keepOutcomeOfOne(Inapplicable why) => switch (why) {
      RowNotReadYet() => const KeepNotYet(),
      RowChangedAgain() => const KeepChangedAgain(),
      RowGone() => const KeepGone(),
      ReplacementOutOfScope() => KeepOutOfScope('$why'),
      NoSuchOp() ||
      NotInThatState() ||
      HeldBack() ||
      NoSuchAttempt() ||
      NotInAttempt() ||
      NotOfAnotherLife() ||
      OpIdTaken() ||
      AlreadyHeld() ||
      NotJson() ||
      StandingBlocks() ||
      OutOfOrder() ||
      OtherClient() ||
      OtherEntity() ||
      PageBeingRestored() ||
      StartedInAnotherLife() ||
      OlderResult() ||
      SameResult() ||
      AnswerAlreadyHandled() ||
      NothingSetAsideToDiscard() ||
      NothingClaimed() ||
      ConnectionAlreadyEnded() ||
      FromAnEndedSession() =>
        KeepNotSaved('$why'),
    };
