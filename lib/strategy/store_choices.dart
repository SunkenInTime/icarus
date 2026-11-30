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
  return switch (await store.record(reader, strategyId, [
    for (final conflict in held) UserUsedCloud(conflict.entry.id),
  ])) {
    Saved(:final value) => switch ([
        for (final outcome in value.outcomes)
          if (outcome case ReportNotApplicable(:final why)) why,
      ]) {
        [] => ChoiceSaved(held.length),
        final why => ChoiceNotSaved(why.join('; ')),
      },
    NothingToSave() => const NothingHeld(),
    Refused(:final reason) => ChoiceNotSaved('$reason'),
    NotSaved(:final failure) => ChoiceNotSaved('$failure'),
    SaveInDoubt() => const ChoiceInDoubt(),
  };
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
    switch (cloud.views[entry.id]?.state) {
      case NeedsUser(
          reason: ChangedSinceDrawn() ||
              RefusedByServer(refusal: RejectedByServer())
        ):
        blocked.add(row);
      default:
        blocked.remove(row);
    }
  }
  return blocked;
}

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
  return switch (await store.record(reader, strategyId, [
    for (final opId in onPage) UserDiscarded(opId),
  ])) {
    Saved(:final value) => switch ([
        for (final outcome in value.outcomes)
          if (outcome case ReportNotApplicable(:final why)) why,
      ]) {
        [] => ChoiceSaved(onPage.length),
        final why => ChoiceNotSaved(why.join('; ')),
      },
    NothingToSave() => const NothingHeld(),
    Refused(:final reason) => ChoiceNotSaved('$reason'),
    NotSaved(:final failure) => ChoiceNotSaved('$failure'),
    SaveInDoubt() => const ChoiceInDoubt(),
  };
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

bool _waitsForRead(Inapplicable why) => switch (why) {
      RowNotReadYet() || RowGone() || RowChangedAgain(held: null) => true,
      _ => false,
    };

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
  for (final entry in cloud.queue.entries) {
    if ((entry, cloud.views[entry.id]?.state)
        case (
          final PendingOp pending,
          NeedsUser(reason: RefusedAsPageDeleted()),
        )
        when pagesNeeded(pending.op).contains(pageId) &&
            shown.containsKey(pending.id)) {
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
  if (events.isEmpty) return const NothingToResend();
  return switch (await store.record(reader, strategyId, events)) {
    Saved(:final value) => switch ([
        for (final outcome in value.outcomes)
          if (outcome case ReportNotApplicable(:final why)) why,
      ]) {
        [] => Resent(events.length),
        final why when why.every(_waitsForRead) =>
          ResendWaitsForRead(why.length),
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
