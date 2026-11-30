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

typedef HeldConflict = ({PendingOp entry, bool itemGone});

Future<List<HeldConflict>> heldConflicts(
  LibraryStore store,
  String strategyId,
) async {
  final content = switch (await store.readStrategy(strategyId)) {
    Found(:final value) when value.sync is CloudStrategy => value,
    _ => null,
  };
  if (content == null) return const [];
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
  if (held.isEmpty) return const NothingHeld();
  return choiceOf(
    await store.record(reader, strategyId, [
      for (final conflict in held) UserUsedCloud(conflict.entry.id),
    ]),
    held.length,
  );
}

Future<Set<String>> undoBlockedRows(
  LibraryStore store,
  String strategyId,
) async {
  final cloud = switch (await store.readStrategy(strategyId)) {
    Found(value: StrategyContent(sync: final CloudStrategy cloud)) => cloud,
    _ => null,
  };
  if (cloud == null) return const {};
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

Future<Set<String>> pagesWithStoreWork(
  LibraryStore store,
  String strategyId,
) async =>
    switch (await store.readStrategy(strategyId)) {
      Found(value: StrategyContent(sync: CloudStrategy(:final queue))) => {
          for (final entry in queue.entries)
            if (entry case PendingOp(:final op) when op is! PageDeleteOp)
              ...pagesNeeded(op),
        },
      _ => const {},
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

Map<String, Version?> pageWorkAsDrawn(StrategyRead? drawn, String pageId) =>
    switch (drawn) {
      StrategyContent(sync: CloudStrategy(:final queue)) => {
          for (final entry in queue.entries)
            if (entry case PendingOp(:final id, :final op)
                when pagesNeeded(op).contains(pageId))
              id: serverVersionAsDrawn(queue, targetOf(op)),
        },
      _ => const {},
    };

sealed class Resend {
  const Resend();
}

final class Resent extends Resend {
  const Resent(this.changes);

  final int changes;
}

final class ResendWaitsForRead extends Resend {
  const ResendWaitsForRead(this.waiting);

  final int waiting;
}

final class NothingToResend extends Resend {
  const NothingToResend();
}

final class ResendNotSaved extends Resend {
  const ResendNotSaved(this.why);

  final String why;
}

final class ResendInDoubt extends Resend {
  const ResendInDoubt();
}

Future<Resend> resendRefusedOnPage(
  LibraryStore store,
  Account reader,
  String strategyId,
  String pageId,
  Map<String, Version?> shown,
) async {
  final cloud = switch (await store.readStrategy(strategyId)) {
    Found(value: StrategyContent(sync: final CloudStrategy cloud)) => cloud,
    _ => null,
  };
  if (cloud == null) return const ResendNotSaved('the strategy is not stored');
  final events = <QueueEvent>[];
  var unread = 0;
  for (final entry in cloud.queue.entries) {
    if ((entry, cloud.views[entry.id]?.state)
        case (
          final PendingOp pending,
          NeedsUser(reason: RefusedAsPageDeleted()),
        )
        when pagesNeeded(pending.op).contains(pageId) &&
            shown.containsKey(pending.id)) {
      if (!readSinceRefusal(cloud.queue, pending)) {
        unread++;
        continue;
      }
      switch (StrategyOp.decode({
        ...pending.op.toJson(),
        'opId': const Uuid().v4(),
      })) {
        case Read(:final value):
          events.add(UserKeptMine(
            pending.id,
            value,
            authored: const AuthoredNoRow(),
            shownVersion: shown[pending.id],
          ));
        case CouldNotRead(:final problem):
          return ResendNotSaved(problem);
      }
    }
  }
  if (events.isEmpty) {
    return unread > 0 ? ResendWaitsForRead(unread) : const NothingToResend();
  }
  return switch (await store.record(reader, strategyId, events)) {
    Saved(:final value) => switch ([
        for (final outcome in value.outcomes)
          if (outcome case ReportNotApplicable(:final why)) why,
      ]) {
        [] when unread > 0 => ResendWaitsForRead(unread),
        [] => Resent(events.length),
        final why => ResendNotSaved(why.join('; ')),
      },
    NothingToSave() => const NothingToResend(),
    Refused(:final reason) => ResendNotSaved('$reason'),
    NotSaved(:final failure) => ResendNotSaved('$failure'),
    SaveInDoubt() => const ResendInDoubt(),
  };
}

Future<bool> restoreQueued(
  LibraryStore store,
  String strategyId,
  String pageId,
) async =>
    switch (await store.readStrategy(strategyId)) {
      Found(value: StrategyContent(sync: CloudStrategy(:final queue))) =>
        queue.entries.any((entry) =>
            entry is PendingOp &&
            entry.op is PageRestoreOp &&
            pagesNeeded(entry.op).contains(pageId)),
      _ => false,
    };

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

Future<T?> firstAnswer<T extends Object>({
  required Future<T?> Function() check,
  required Stream<Object?> changes,
  required Future<void> giveUp,
}) async {
  final done = Completer<T?>();
  final recheck = Rerun(() async {
    if (done.isCompleted) return;
    final answer = await check();
    if (answer != null && !done.isCompleted) done.complete(answer);
  });
  final watching = changes.listen((_) => recheck());
  recheck();
  unawaited(giveUp.then((_) {
    if (!done.isCompleted) done.complete(null);
  }));
  try {
    return await done.future;
  } finally {
    unawaited(watching.cancel());
  }
}

sealed class ResendEnd {
  const ResendEnd();
}

final class ResendLanded extends ResendEnd {
  const ResendLanded(this.changes);

  final int changes;
}

final class ResendAnswered extends ResendEnd {
  const ResendAnswered(this.answer);

  final Resend answer;
}

Future<ResendEnd?> resendOnceRead(Future<Resend> Function() attempt) async =>
    switch (await attempt()) {
      Resent(:final changes) => ResendLanded(changes),
      NothingToResend() => const ResendLanded(0),
      ResendWaitsForRead() => null,
      final answer && (ResendNotSaved() || ResendInDoubt()) =>
        ResendAnswered(answer),
    };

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
                            page.publicId == pageId && page is! TrashedPage)))
              pending.id,
        ],
      _ => const [],
    };

Future<int> pageBackWork(LibraryStore store, String strategyId) async =>
    switch (await store.readStrategy(strategyId)) {
      Found(:final value) => _pageBack(value).length,
      _ => 0,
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

Future<ResendEnd?> resendWhenRead({
  required Future<Resend> Function() attempt,
  required Stream<Object?> changes,
  required Future<void> until,
}) =>
    firstAnswer<ResendEnd>(
      check: () => resendOnceRead(attempt),
      changes: changes,
      giveUp: until,
    );
