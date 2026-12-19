import 'dart:async';

import 'package:icarus/library_rows/strategy_as_rows.dart';
import 'package:icarus_library/icarus_library.dart';

sealed class PagePictures {
  const PagePictures();
}

final class PicturesOnPage extends PagePictures {
  PicturesOnPage(Set<String> referenced, Map<String, PictureAsset> known)
      : referenced = Set.unmodifiable(referenced),
        known = Map.unmodifiable(known);

  final Set<String> referenced;
  final Map<String, PictureAsset> known;

  Set<String> get unknown => referenced.difference(known.keys.toSet());
}

enum PicturesNotListed { contentNotRead, unreadableRows }

final class PicturesNotKnown extends PagePictures {
  const PicturesNotKnown(this.why);

  final PicturesNotListed why;
}

PagePictures picturesOf(PageContent page) {
  final ContentShown shown;
  switch (page.content) {
    case final ContentShown content:
      shown = content;
    case ContentNotRead():
      return const PicturesNotKnown(PicturesNotListed.contentNotRead);
  }
  if (page.unknownKinds.isNotEmpty || page.unplaced.isNotEmpty) {
    return const PicturesNotKnown(PicturesNotListed.unreadableRows);
  }
  final referenced = picturesOfRows(
    page.page.publicId,
    page.elements,
    page.lineupGroups,
  );
  if (referenced == null) {
    return const PicturesNotKnown(PicturesNotListed.unreadableRows);
  }
  return PicturesOnPage(referenced, shown.pictures);
}

Set<String>? picturesOfRows(
  String pagePublicId,
  Iterable<ElementRow> elements,
  Iterable<LineupGroupRow> lineupGroups,
) {
  final referenced = <String>{};
  for (final element in elements) {
    switch (element) {
      case LiveElement(:final publicId, :final payload)
          when payload.kind == ElementKind.image:
        referenced.add(switch (payload.data[pictureIdField]) {
          final String id when id.isNotEmpty => id,
          _ => publicId,
        });
      case UnreadableElement():
        return null;
      case _:
        break;
    }
  }
  final groups = <LiveLineupGroup>[];
  for (final group in lineupGroups) {
    switch (group) {
      case final LiveLineupGroup live:
        groups.add(live);
      case UnreadableLineupGroup():
        return null;
      case _:
        break;
    }
  }
  final graph = lineupGraphOfGroups(pagePublicId, groups);
  if (graph == null) return null;
  for (final link in graph.links) {
    for (final image in link.images) {
      referenced.add(image.id);
    }
  }
  return referenced;
}

final class PicturesHeld {
  PicturesHeld(Set<String> held, {required this.complete})
      : held = Set.unmodifiable(held);

  static final nothing = PicturesHeld(const {}, complete: true);
  static final unknown = PicturesHeld(const {}, complete: false);

  final Set<String> held;
  final bool complete;

  bool? holds(String pictureId) =>
      held.contains(pictureId) ? true : (complete ? false : null);
}

Future<PicturesHeld> picturesHeld(
  LibraryStore store,
  String strategyPublicId,
  Set<String> pictureIds,
) async {
  var changed = false;
  final watching = store.changes.listen((change) {
    if (_concerns(change, strategyPublicId)) changed = true;
  });
  try {
    final scanned = await _scan(store, strategyPublicId, pictureIds);
    return changed ? PicturesHeld(scanned.held, complete: false) : scanned;
  } finally {
    unawaited(watching.cancel());
  }
}

bool _concerns(StoreChange change, String strategyPublicId) => switch (change) {
      StrategyEdited(strategyPublicId: final id) ||
      StrategyRefreshed(strategyPublicId: final id) ||
      StrategyRefused(strategyPublicId: final id) ||
      StoredResultsDropped(strategyPublicId: final id) ||
      StoredTrashUnreadable(strategyPublicId: final id) =>
        id == strategyPublicId,
      LibraryEdited(
        :final summaries,
        :final removedStrategies,
        :final removedUnreadableStrategies,
      ) =>
        summaries.any((summary) => summary.publicId == strategyPublicId) ||
            removedStrategies.contains(strategyPublicId) ||
            removedUnreadableStrategies.isNotEmpty,
      DraftEdited() => false,
    };

Future<PicturesHeld> _scan(
  LibraryStore store,
  String strategyPublicId,
  Set<String> pictureIds,
) async {
  final List<PageRow> pages;
  switch (await store.readStrategy(strategyPublicId)) {
    case Found(:final value):
      pages = value.pages;
    case NotFound():
      return PicturesHeld.nothing;
    case NotRead() || InUnreadableStrategy():
      return PicturesHeld.unknown;
  }
  final held = <String>{};
  var complete = true;
  for (final page in pages) {
    switch (await store.readPage(strategyPublicId, page.publicId)) {
      case Found(value: PageContent(content: ContentShown()) && final shown):
        final seen = _picturesShownBy(shown, pictureIds);
        held.addAll(seen.held);
        complete &= seen.everyRowRead;
      case Found():
        complete = false;
      case NotFound():
        break;
      case NotRead() || InUnreadableStrategy():
        complete = false;
    }
  }
  return PicturesHeld(
    held,
    complete: complete && await _keepsNoChange(store, strategyPublicId),
  );
}

Future<bool> _keepsNoChange(
        LibraryStore store, String strategyPublicId) async =>
    switch (await store.readStrategy(strategyPublicId)) {
      Found(value: StrategyContent(sync: CloudStrategy(:final queue))) =>
        queue.entries.isEmpty && queue.strategy.setAside is NothingSetAside,
      Found(value: StrategyContent(sync: LocalStrategy())) ||
      NotFound() =>
        true,
      _ => false,
    };

({Set<String> held, bool everyRowRead}) _picturesShownBy(
  PageContent page,
  Set<String> pictureIds,
) {
  final held = <String>{};
  var everyRowRead = page.unknownKinds.isEmpty && page.unplaced.isEmpty;
  for (final element in page.elements) {
    switch (element) {
      case LiveElement(:final publicId, :final payload)
          when payload.kind == ElementKind.image:
        final picture = switch (payload.data[pictureIdField]) {
          final String id when id.isNotEmpty => id,
          _ => publicId,
        };
        if (pictureIds.contains(picture)) held.add(picture);
      case UnreadableElement():
        everyRowRead = false;
      case _:
        break;
    }
  }
  for (final group in page.lineupGroups) {
    switch (group) {
      case LiveLineupGroup(:final payload):
        held.addAll(pictureIds.where(
          (id) => _mentions(payload.data.toJson(), id),
        ));
      case UnreadableLineupGroup():
        everyRowRead = false;
      case _:
        break;
    }
  }
  return (held: held, everyRowRead: everyRowRead);
}

bool _mentions(Object? json, String id) => switch (json) {
      final String value => value == id,
      final Map<String, Object?> map => map.values.any((v) => _mentions(v, id)),
      final List<Object?> list => list.any((v) => _mentions(v, id)),
      _ => false,
    };

Future<Set<String>?> picturesInDraft(
  LibraryStore store,
  String strategyPublicId,
) async {
  final StrategyContent draft;
  switch (await store.readStrategy(strategyPublicId, draft: true)) {
    case Found(:final value):
      draft = value;
    case NotFound() || NotRead() || InUnreadableStrategy():
      return null;
  }
  if (draft.unplaced.isNotEmpty) return null;
  final referenced = <String>{};
  for (final page in draft.pages) {
    switch (await store.readPage(
      strategyPublicId,
      page.publicId,
      draft: true,
    )) {
      case Found(:final value):
        switch (picturesOf(value)) {
          case PicturesOnPage(referenced: final onPage):
            referenced.addAll(onPage);
          case PicturesNotKnown():
            return null;
        }
      case NotFound() || NotRead() || InUnreadableStrategy():
        return null;
    }
  }
  return referenced;
}
