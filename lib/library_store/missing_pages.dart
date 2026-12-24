import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus/library_store/call_governor.dart';
import 'package:icarus/library_store/live_results.dart';
import 'package:icarus_library/icarus_library.dart';

const _betweenPages = Duration(milliseconds: 25);

enum StoreFill { ended, connectionLost }

Future<StoreFill> handMissingPagesToStore(
  RemoteFullStrategySnapshot full, {
  required ResultPoint point,
  required LibraryStore store,
  required Account account,
  required LiveResults live,
  required int? Function() connection,
  required bool Function() stillWanted,
}) async {
  final readOn = connection();
  final strategyId = full.header.publicId;
  final held = switch (await store.readStrategy(strategyId)) {
    Found(value: StrategyContent(sync: final CloudStrategy cloud)) => {
        ...cloud.queue.shown.pages.keys
      }.difference(cloud.queue.shown.pagesToRead),
    _ => const <String>{},
  };
  for (final page in full.pages) {
    final pageId = page.page.publicId;
    if (held.contains(pageId)) continue;
    await Future<void>.delayed(_betweenPages);
    if (!stillWanted()) return StoreFill.ended;
    if (readOn == null || connection() != readOn) {
      return StoreFill.connectionLost;
    }
    final subject = ReadOfPage(pageId);
    live
      ..liveOpened(strategyId, subject)
      ..livePageArrived(
        strategyId,
        subject,
        account,
        LivePageAnswer(_pageOf(full, page), pagePublicId: pageId, point: point),
      )
      ..liveClosed(strategyId, subject);
  }
  return StoreFill.ended;
}

RemotePageSnapshot _pageOf(
  RemoteFullStrategySnapshot full,
  RemoteFullPage page,
) {
  final elements = full.elementsByPage[page.page.publicId] ?? const [];
  final lineups = full.lineupsByPage[page.page.publicId] ?? const [];
  final named = <String>{};
  void collect(Object? value) {
    switch (value) {
      case final String text:
        named.add(text);
      case final Map<Object?, Object?> map:
        map.values.forEach(collect);
      case final List<Object?> list:
        list.forEach(collect);
    }
  }

  if (full.assetsById.isNotEmpty) {
    for (final element in elements) {
      if (!element.deleted) collect(element.payload);
    }
    for (final lineup in lineups) {
      if (!lineup.deleted) collect(lineup.payload);
    }
  }
  return RemotePageSnapshot(
    page: page.page,
    content: page.content,
    elements: elements,
    lineups: lineups,
    assetsById: {
      for (final MapEntry(key: id, value: asset) in full.assetsById.entries)
        if (named.contains(id)) id: asset,
    },
  );
}
