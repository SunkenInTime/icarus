import 'dart:convert';

import 'package:icarus/collab/collab_models.dart';

class RemotePagePrint {
  const RemotePagePrint({
    required this.strategyPublicId,
    required this.pageId,
    required this.fingerprint,
  });

  final String strategyPublicId;
  final String pageId;
  final String fingerprint;

  @override
  bool operator ==(Object other) {
    return other is RemotePagePrint &&
        strategyPublicId == other.strategyPublicId &&
        pageId == other.pageId &&
        fingerprint == other.fingerprint;
  }

  @override
  int get hashCode => Object.hash(
        strategyPublicId,
        pageId,
        fingerprint,
      );
}

final _printsOf = Expando<Map<String, RemotePagePrint?>>();
final _rowPrints = Expando<String>();

RemotePagePrint? remotePagePrintOf(
  RemoteEditorSnapshot snapshot,
  String pageId,
) {
  final prints = _printsOf[snapshot] ??= {};
  return prints.containsKey(pageId)
      ? prints[pageId]
      : prints[pageId] = _printOf(snapshot, pageId);
}

RemotePagePrint? _printOf(RemoteEditorSnapshot snapshot, String pageId) {
  RemotePage? page;
  for (final candidate in snapshot.pages) {
    if (candidate.publicId == pageId) {
      page = candidate;
      break;
    }
  }
  if (page == null) {
    return null;
  }
  final pageSnapshot = snapshot.activePage;
  if (pageSnapshot == null || pageSnapshot.page.publicId != pageId) {
    return null;
  }

  final elements = [
    ...snapshot.elementsByPage[pageId] ?? const <RemoteElement>[]
  ]..sort(_compareRemoteElements);
  final lineups = [...snapshot.lineupsByPage[pageId] ?? const <RemoteLineup>[]]
    ..sort(_compareRemoteLineups);
  final assets = snapshot.assetsById.values.toList()
    ..sort((a, b) => a.publicId.compareTo(b.publicId));

  final header = snapshot.header;
  final fingerprint = [
    jsonEncode({
      'strategy': {
        'mapData': header.mapData,
        'themeProfileId': header.themeProfileId,
        'themeOverridePalette': header.themeOverridePalette,
      },
      'page': {
        'publicId': page.publicId,
        'name': page.name,
        'sortIndex': page.sortIndex,
        'isAttack': page.isAttack,
        'revision': page.revision,
        'contentRevision': pageSnapshot.content.revision,
        'settings': pageSnapshot.content.settings,
      },
      'assets': [
        for (final asset in assets)
          {
            'publicId': asset.publicId,
            'fileExtension': asset.fileExtension,
            'mimeType': asset.mimeType,
            'width': asset.width,
            'height': asset.height,
            'url': asset.url,
            'legacyStoragePath': asset.legacyStoragePath,
          },
      ],
    }),
    [
      for (final element in elements)
        _rowPrints[element] ??= jsonEncode({
          'publicId': element.publicId,
          'elementType': element.elementType,
          'payload': element.payload,
          'sortIndex': element.sortIndex,
          'revision': element.revision,
          'deleted': element.deleted,
        }),
    ].join(','),
    [
      for (final lineup in lineups)
        _rowPrints[lineup] ??= jsonEncode({
          'publicId': lineup.publicId,
          'payload': lineup.payload,
          'sortIndex': lineup.sortIndex,
          'revision': lineup.revision,
          'deleted': lineup.deleted,
        }),
    ].join(','),
  ].join('|');

  return RemotePagePrint(
    strategyPublicId: snapshot.header.publicId,
    pageId: pageId,
    fingerprint: fingerprint,
  );
}

int _compareRemoteElements(RemoteElement a, RemoteElement b) {
  final sortCompare = a.sortIndex.compareTo(b.sortIndex);
  if (sortCompare != 0) {
    return sortCompare;
  }
  return a.publicId.compareTo(b.publicId);
}

int _compareRemoteLineups(RemoteLineup a, RemoteLineup b) {
  final sortCompare = a.sortIndex.compareTo(b.sortIndex);
  if (sortCompare != 0) {
    return sortCompare;
  }
  return a.publicId.compareTo(b.publicId);
}
