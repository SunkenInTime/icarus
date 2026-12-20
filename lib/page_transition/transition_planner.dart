import 'dart:convert';

import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/map_doors.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/page_copy_id.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/strategy_page.dart';

/// Shared page-transition planning used by both the live page switch and the
/// video exporter, so the two can never drift apart.
class TransitionPlanner {
  const TransitionPlanner._();

  static Map<String, PlacedWidget> placedWidgetMap({
    required List<PlacedAgentNode> agents,
    required List<PlacedAbility> abilities,
    required List<PlacedText> text,
    required List<PlacedImage> images,
    required List<PlacedUtility> utilities,
    required MapValue map,
  }) {
    final placed = <String, PlacedWidget>{};
    for (final a in agents) {
      placed[a.id] = a;
    }
    for (final ab in abilities) {
      placed[ab.id] = ab;
    }
    for (final t in text) {
      placed[t.id] = t;
    }
    for (final img in images) {
      placed[img.id] = img;
    }
    for (final u in utilities) {
      // A door turns in its own layer.
      if (mapDoorOfRow(u, map) == null) placed[u.id] = u;
    }
    return placed;
  }

  static Map<String, PlacedWidget> placedWidgetMapForPage(
    StrategyPage page,
    MapValue map,
  ) {
    return placedWidgetMap(
      agents: page.agentData,
      abilities: page.abilityData,
      text: page.textData,
      images: page.imageData,
      utilities: page.utilityData,
      map: map,
    );
  }

  static List<PageTransitionEntry> diff(
    Map<String, PlacedWidget> prev,
    Map<String, PlacedWidget> next,
  ) {
    final entries = <PageTransitionEntry>[];
    var order = 0;
    final copiedFrom = _pairedCopies(prev, next);
    final paired = copiedFrom.values.toSet();

    next.forEach((id, to) {
      final from = prev[id] ?? prev[copiedFrom[id]];
      if (from != null) {
        if (PageTransitionEntry.visualsDiffer(from, to)) {
          entries
              .add(PageTransitionEntry.move(from: from, to: to, order: order));
        } else {
          // Unchanged: include as 'none' so it stays visible while base view is hidden
          entries.add(PageTransitionEntry.none(to: to, order: order));
        }
      } else {
        entries.add(PageTransitionEntry.appear(to: to, order: order));
      }
      order++;
    });

    prev.forEach((id, from) {
      if (!next.containsKey(id) && !paired.contains(id)) {
        entries.add(PageTransitionEntry.disappear(from: from, order: order));
        order++;
      }
    });

    return entries;
  }

  /// Items of [next] paired with an item of [prev] by the id they were
  /// copied from (see page_copy_id.dart), next id to prev id. Items with
  /// the same id pair first. Then items of one root and one kind of item
  /// (see [_kind]) pair. When a root is on a page more than once, which a
  /// paste beside its original made until #1190, they pair so that together
  /// they move least; a guess, and what is left over appears or disappears.
  static Map<String, String> _pairedCopies(
    Map<String, PlacedWidget> prev,
    Map<String, PlacedWidget> next,
  ) {
    Map<(String, Object), List<String>> byRoot(
      Map<String, PlacedWidget> page,
      Map<String, PlacedWidget> other,
    ) {
      final roots = <(String, Object), List<String>>{};
      page.forEach((id, widget) {
        if (other.containsKey(id)) return;
        (roots[(pageCopyRoot(id), _kind(widget))] ??= []).add(id);
      });
      return roots;
    }

    final prevByRoot = byRoot(prev, next);
    final pairs = <String, String>{};
    byRoot(next, prev).forEach((root, nextIds) {
      final prevIds = prevByRoot[root];
      if (prevIds == null) return;
      double apart(int nextAt, int prevAt) =>
          (next[nextIds[nextAt]]!.position - prev[prevIds[prevAt]]!.position)
              .distanceSquared;
      final closestFirst = [
        for (var nextAt = 0; nextAt < nextIds.length; nextAt++)
          for (var prevAt = 0; prevAt < prevIds.length; prevAt++)
            (apart: apart(nextAt, prevAt), nextAt: nextAt, prevAt: prevAt),
      ]..sort((a, b) {
          if (a.apart != b.apart) return a.apart.compareTo(b.apart);
          if (a.nextAt != b.nextAt) return a.nextAt.compareTo(b.nextAt);
          return a.prevAt.compareTo(b.prevAt);
        });
      final from = <int, int>{};
      for (final (:nextAt, :prevAt, apart: _) in closestFirst) {
        if (from.containsKey(nextAt) || from.containsValue(prevAt)) continue;
        from[nextAt] = prevAt;
      }
      for (var swapped = true; swapped;) {
        swapped = false;
        for (final a in from.keys) {
          for (final b in from.keys) {
            final (fromA, fromB) = (from[a]!, from[b]!);
            if (apart(a, fromB) + apart(b, fromA) <
                apart(a, fromA) + apart(b, fromB)) {
              from[a] = fromB;
              from[b] = fromA;
              swapped = true;
            }
          }
        }
      }
      from.forEach((nextAt, prevAt) {
        pairs[nextIds[nextAt]] = prevIds[prevAt];
      });
    });
    return pairs;
  }

  /// What an item is, for pairing copies. An agent is one kind with or
  /// without its view cone: a player alive on one page and dead on the
  /// next (a replay capture) is the same player.
  static Object _kind(PlacedWidget widget) =>
      widget is PlacedAgentNode ? PlacedAgentNode : widget.runtimeType;

  /// Whether the drawing layer changes between two pages, and therefore
  /// whether it should fade in early during the transition. Compares the
  /// serialized form so geometry/style edits count, not just added or
  /// removed strokes. A copied stroke counts as its original (see
  /// page_copy_id.dart): a cloud page copy gives each its own id.
  static bool drawingsChanged(
    List<DrawingElement> prev,
    List<DrawingElement> next,
  ) {
    if (identical(prev, next)) return false;
    if (prev.length != next.length) return true;
    return _drawingsByRoot(prev) != _drawingsByRoot(next);
  }

  static String _drawingsByRoot(List<DrawingElement> drawings) => jsonEncode([
        for (final drawing
            in jsonDecode(DrawingProvider.objectToJson(drawings)) as List)
          {
            ...drawing as Map,
            if (drawing['id'] case final String id) 'id': pageCopyRoot(id),
          },
      ]);
}
