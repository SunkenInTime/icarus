part of 'queue.dart';

enum ResultFit {
  applies,
  adopts,
  listFirst,
  same,
  older,
  differsFromList,
  startedInAnotherLife,
}

ResultFit resultFit(
  Shown shown,
  ArrivedBase base,
  Arrival arrival, {
  required Set<String> deletedHere,
}) {
  final held = shown.strategy?.life;
  if (shown.fence case final fence? when arrival.order.isBefore(fence)) {
    return ResultFit.startedInAnotherLife;
  }
  final taken = shown.takenFor(base);
  if (taken case final taken? when arrival.order.isBefore(taken)) {
    return ResultFit.older;
  }
  if (shown.owedBy(base) case final owed? when !owed.paidBy(arrival, base)) {
    return ResultFit.older;
  }
  if (base case PageRead(:final page)) {
    if (shown.leftAt[page.publicId] case final left?
        when arrival.order.isBefore(left)) {
      return ResultFit.older;
    }
  }
  final againstList = _pageFitAgainstList(shown, base, arrival);
  if (taken == arrival.order) {
    return againstList == ResultFit.older ? ResultFit.older : ResultFit.same;
  }
  if (againstList case final fit?) return fit;
  return switch (base) {
    HeaderRead(:final strategy) => switch ((held, createdAtOf(strategy))) {
      (_, final listed?) when listed == _refusedLife(shown.list) =>
        ResultFit.older,
      (_, final listed?) when (namedLifeOf(shown.list) ?? listed) > listed =>
        ResultFit.older,
      (final held?, final listed?)
          when namedLifeOf(shown.list) != null && listed != held =>
        ResultFit.adopts,
      (final held?, final listed?) when listed > held => ResultFit.adopts,
      (final held?, final listed?)
          when listed < held && _refusedLife(shown.list) == held =>
        ResultFit.adopts,
      (final held?, final listed?) when listed < held => ResultFit.older,
      _ => ResultFit.applies,
    },
    PageRead(:final page) => switch (shown.pages[page.publicId]) {
      null when page is TrashedPage => ResultFit.applies,
      null => ResultFit.listFirst,
      final listed => switch ((listed.life, createdAtOf(page))) {
        (final listed?, final read?) when read > listed => ResultFit.listFirst,
        (final listed?, final read?) when read < listed => ResultFit.older,
        _ => ResultFit.applies,
      },
    },
    PageGone(:final pagePublicId) when deletedHere.contains(pagePublicId) =>
      ResultFit.listFirst,
    PageGone() || StrategyGone() => ResultFit.applies,
  };
}

bool pageKnownGone(Shown shown, String page) =>
    !shown.pages.containsKey(page) &&
    (shown.goneByResult(page) || shown.listCurrentFor(page));

Set<String> _pagesDeletedHere(_Edit edit) {
  final drawn = {
    ...edit.shown.pages.keys,
    for (final work in edit.landed) ?pageMadeBy(work.op),
  };
  return {
    for (final op in _unlistedRenumbers(edit))
      if (op case PageDeleteOp(
        :final pagePublicId,
      ) when drawn.contains(pagePublicId))
        pagePublicId,
  };
}

Iterable<StrategyOp> _unlistedRenumbers(_Edit edit) => [
  for (final entry in edit.entries)
    if (entry case PendingOp(
      :final op,
    ) when landingOf(edit.original, entry) == Landing.mayHaveLanded)
      op,
  for (final work in edit.landed)
    if (!_alreadyShown(edit.shown, work)) work.op,
].where(renumbersPages);

ArrivedBase _contentOnlyBeforeItsList(_Edit edit, ArrivedBase base) {
  if (base is! PageRead || _unlistedRenumbers(edit).isEmpty) return base;
  final held = edit.shown.pages[base.page.publicId];
  final ahead = held != null && outranks(versionOfRow(base.page), held.version);
  return ahead ? base.contentOnly() : base;
}

ResultFit? _pageFitAgainstList(Shown shown, ArrivedBase base, Arrival arrival) {
  final (page, claim) = switch (base) {
    PageRead(:final page) => (page.publicId, PageExistence.of(page)),
    PageGone(:final pagePublicId) => (pagePublicId, PageExistence.absent),
    HeaderRead() || StrategyGone() => (null, null),
  };
  if (page == null || shown.listTaken == null) return null;
  final held = shown.existenceOf(page);
  if (shown.listTaken == arrival.order) {
    return held == claim ? null : ResultFit.differsFromList;
  }
  if (!shown.listIsNewerThan(arrival)) return null;
  if (base is PageGone || held == PageExistence.absent) return ResultFit.older;
  final heldLife = (shown.pages[page] ?? shown.trashed[page])!.life;
  return heldLife == createdAtOf((base as PageRead).page)
      ? ResultFit.applies
      : ResultFit.older;
}

String? _subjectOf(ArrivedBase base) => switch (base) {
  HeaderRead() || StrategyGone() => null,
  PageRead(:final page) => page.publicId,
  PageGone(:final pagePublicId) => pagePublicId,
};

int? _refusedLife(ReadState list) => switch (list) {
  ReadOwed(:final unlessLife) || ReadRefused(:final unlessLife) => unlessLife,
  NotReadThisSession() || ReadThisSession() => null,
};
