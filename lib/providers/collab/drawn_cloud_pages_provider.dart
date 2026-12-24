import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/page_changes.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';

final drawnCloudPagesProvider = Provider<DrawnPages?>((ref) {
  final snapshot = ref.watch(remoteEditorSnapshotProvider).valueOrNull;
  if (snapshot == null) return null;
  return DrawnPages(drawPages(snapshot.shell.pages, const []));
});

final pagesMixSidesProvider = Provider<bool>((ref) {
  final pages = ref.watch(drawnCloudPagesProvider)?.pages ?? const [];
  final activePageId = ref.watch(
    strategyPageSessionProvider.select((session) => session.activePageId),
  );
  final isAttack = ref.watch(mapProvider.select((state) => state.isAttack));
  return pages.any(
    (page) => page.publicId != activePageId && page.isAttack != isAttack,
  );
});

/// A list of drawn pages that compares by its pages, so what reads it
/// rebuilds only when a page it shows changes.
@immutable
class DrawnPages {
  const DrawnPages(this.pages);

  final List<DrawnPage> pages;

  DrawnPage? byId(String pageId) =>
      pages.where((page) => page.publicId == pageId).firstOrNull;

  @override
  bool operator ==(Object other) =>
      other is DrawnPages && listEquals(other.pages, pages);

  @override
  int get hashCode => Object.hashAll(pages);
}
