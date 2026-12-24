import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus/library_store/call_governor.dart';
import 'package:icarus/library_store/live_results.dart';
import 'package:icarus_library/icarus_library.dart';

const _lookAgainAfter = Duration(milliseconds: 25);
const _senderStuckAfter = Duration(seconds: 5);

enum StoreFill { ended, connectionLost }

Future<StoreFill> handMissingPagesToStore(
  RemoteFullStrategySnapshot full, {
  required ResultPoint point,
  required LibraryStore store,
  required Account account,
  required LiveResults live,
  required int? Function() connection,
  required Future<({int client, int connection})> Function() generation,
  required bool Function(ReadOf subject) waitsToBeTaken,
  required bool Function() stillWanted,
}) async {
  final strategyId = full.header.publicId;
  final readOn = connection();
  final ({int client, int connection}) now;
  try {
    now = await generation();
  } catch (_) {
    return StoreFill.connectionLost;
  }
  if (now != (client: point.client, connection: point.connection)) {
    return StoreFill.connectionLost;
  }
  StoreFill? stopped() {
    if (!stillWanted()) return StoreFill.ended;
    return readOn == null || connection() != readOn
        ? StoreFill.connectionLost
        : null;
  }

  Future<StoreFill?> taken(ReadOf subject) async {
    var waited = Duration.zero;
    while (waitsToBeTaken(subject)) {
      if (waited >= _senderStuckAfter) return StoreFill.ended;
      await Future<void>.delayed(_lookAgainAfter);
      waited += _lookAgainAfter;
      if (stopped() case final stop?) return stop;
    }
    return stopped();
  }

  for (final page in full.pages) {
    if (await taken(const ReadOfList()) case final stop?) return stop;
    final wanted = await _wants(store, strategyId, page.page);
    if (stopped() case final stop?) return stop;
    if (!wanted) continue;
    final pageId = page.page.publicId;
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
    if (await taken(subject) case final stop?) return stop;
  }
  return StoreFill.ended;
}

Future<bool> _wants(
  LibraryStore store,
  String strategyId,
  RemotePage page,
) async {
  final Shown shown;
  switch (await store.readStrategy(strategyId)) {
    case Found(value: StrategyContent(sync: final CloudStrategy cloud)):
      shown = cloud.queue.shown;
    case NotFound():
      return true;
    case _:
      return false;
  }
  final listed = shown.pages[page.publicId];
  if (shown.headerThisSession &&
      (listed == null ||
          listed.life != page.createdAt.millisecondsSinceEpoch)) {
    return false;
  }
  return listed == null || shown.pagesToRead.contains(page.publicId);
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
