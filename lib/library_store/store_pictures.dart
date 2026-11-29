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
  final referenced = <String>{};
  for (final element in page.elements) {
    switch (element) {
      case LiveElement(:final publicId, :final payload)
          when payload.kind == ElementKind.image:
        referenced.add(switch (payload.data[pictureIdField]) {
          final String id when id.isNotEmpty => id,
          _ => publicId,
        });
      case UnreadableElement():
        return const PicturesNotKnown(PicturesNotListed.unreadableRows);
      case _:
        break;
    }
  }
  final groups = <LiveLineupGroup>[];
  for (final group in page.lineupGroups) {
    switch (group) {
      case final LiveLineupGroup live:
        groups.add(live);
      case UnreadableLineupGroup():
        return const PicturesNotKnown(PicturesNotListed.unreadableRows);
      case _:
        break;
    }
  }
  final graph = lineupGraphOfGroups(page.page.publicId, groups);
  if (graph == null) {
    return const PicturesNotKnown(PicturesNotListed.unreadableRows);
  }
  for (final link in graph.links) {
    for (final image in link.images) {
      referenced.add(image.id);
    }
  }
  return PicturesOnPage(referenced, shown.pictures);
}

final class PicturesHeld {
  PicturesHeld(Set<String> held, {required this.everyPageRead})
      : held = Set.unmodifiable(held);

  static final nothing = PicturesHeld(const {}, everyPageRead: true);
  static final unknown = PicturesHeld(const {}, everyPageRead: false);

  final Set<String> held;
  final bool everyPageRead;

  bool? holds(String pictureId) =>
      held.contains(pictureId) ? true : (everyPageRead ? false : null);
}

Future<PicturesHeld> picturesHeld(
  LibraryStore store,
  String strategyPublicId,
  Set<String> pictureIds,
) async {
  final List<PageRow> pages;
  final held = <String>{};
  switch (await store.readStrategy(strategyPublicId)) {
    case Found(:final value):
      pages = value.pages;
      switch (value.sync) {
        case CloudStrategy(:final queue):
          for (final entry in [
            ...queue.entries,
            if (queue.strategy.setAside case SetAside(:final entries))
              ...entries,
          ]) {
            final json = switch (entry) {
              PendingOp(:final op) => op.toJson(),
              RetiredOp(:final stored) => stored,
            };
            held.addAll(pictureIds.where((id) => _mentions(json, id)));
          }
        case CloudHeld():
          return PicturesHeld.unknown;
        case _:
          break;
      }
    case NotFound():
      return PicturesHeld.nothing;
    case NotRead() || InUnreadableStrategy():
      return PicturesHeld.unknown;
  }
  var everyPageRead = true;
  for (final page in pages) {
    if (held.length == pictureIds.length) break;
    switch (await store.readPage(strategyPublicId, page.publicId)) {
      case Found(value: PageContent(content: ContentShown()) && final shown):
        final seen = _picturesShownBy(shown, pictureIds);
        held.addAll(seen.held);
        everyPageRead &= seen.everyRowRead;
      case Found():
        everyPageRead = false;
      case NotFound():
        break;
      case NotRead() || InUnreadableStrategy():
        everyPageRead = false;
    }
  }
  return PicturesHeld(held, everyPageRead: everyPageRead);
}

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
