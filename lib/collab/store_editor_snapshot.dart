import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/const/sort_index_order.dart';
import 'package:icarus_library/icarus_library.dart';

final class StoreRowsConverted {
  final _elements = Expando<RemoteElement>('storeElement');
  final _lineups = Expando<RemoteLineup>('storeLineup');
  var converted = 0;

  RemoteElement? element(ElementRow row, String strategyPublicId) {
    if (_elements[row] case final done?) return done;
    final made = _elementOf(row, strategyPublicId);
    if (made == null) return null;
    converted++;
    return _elements[row] = made;
  }

  RemoteLineup? lineup(LineupGroupRow row) {
    if (_lineups[row] case final done?) return done;
    if (row is! ReadableLineupGroupRow) return null;
    converted++;
    return _lineups[row] = RemoteLineup(
      publicId: row.publicId,
      strategyPublicId: row.strategyPublicId,
      pagePublicId: row.pagePublicId,
      payload: row.payload.toJson(),
      sortIndex: row.sortIndex,
      revision: row.revision,
      deleted: row is DeletedLineupGroup,
      createdAt: _lifeOf(row),
    );
  }

  static RemoteElement? _elementOf(ElementRow row, String strategyPublicId) =>
      switch (row) {
        ReadableElementRow(:final payload) => RemoteElement(
            publicId: row.publicId,
            strategyPublicId: strategyPublicId,
            pagePublicId: row.pagePublicId,
            elementType: payload.kind.name,
            payload: payload.toJson(),
            sortIndex: row.sortIndex,
            revision: row.revision,
            deleted: row is DeletedElement,
            createdAt: _lifeOf(row),
          ),
        UnreadableElement(:final deleted) when deleted != true => switch (
              row.toJson()) {
            {
              'payload': final Map<String, Object?> payload,
              'sortIndex': final int sortIndex,
              'revision': final int revision,
            } =>
              RemoteElement(
                publicId: row.publicId,
                strategyPublicId: strategyPublicId,
                pagePublicId: row.pagePublicId,
                elementType: switch (payload['kind']) {
                  final String kind => kind,
                  _ => '',
                },
                payload: payload,
                sortIndex: sortIndex,
                revision: revision,
                deleted: false,
                createdAt: _lifeOf(row),
              ),
            _ => null,
          },
        UnreadableElement() => null,
      };
}

DateTime? _lifeOf(Row row) => switch (createdAtOf(row)) {
      final life? => DateTime.fromMillisecondsSinceEpoch(life, isUtc: true),
      null => null,
    };

DateTime _lifeOr(Row row, DateTime otherwise) => _lifeOf(row) ?? otherwise;

RemoteStrategyShell? storeShellOf(StrategyContent content, Account? reader) {
  final strategy = content.strategy;
  if (strategy is! ReadableStrategy) return null;
  final header = RemoteStrategyHeader(
    publicId: strategy.publicId,
    name: strategy.name,
    mapData: strategy.mapData,
    revision: strategy.revision,
    createdAt: strategy.createdAt,
    updatedAt: strategy.updatedAt,
    themeProfileId: strategy.themeProfileId,
    themeOverridePalette: strategy.themeOverridePalette?.toJson(),
    role: switch ((content.sync, reader)) {
      (final CloudStrategy cloud, final reader?) => switch (
            cloud.roleOf(reader)) {
          RoleKnown(:final role) => role.name,
          RoleUnknown() => null,
        },
      (LocalStrategy(), null) => 'owner',
      _ => null,
    },
  );
  return RemoteStrategyShell(
    header: header,
    pages: [
      for (final page in content.pages)
        if (page is LivePage) _pageOf(page, strategy.updatedAt),
    ],
  );
}

RemotePage _pageOf(LivePage page, DateTime otherwise) {
  final life = _lifeOr(page, otherwise);
  return RemotePage(
    publicId: page.publicId,
    strategyPublicId: page.strategyPublicId,
    name: page.name,
    isAutoNamed: page.isAutoNamed,
    sortIndex: page.sortIndex,
    isAttack: page.isAttack,
    revision: page.revision,
    createdAt: life,
    updatedAt: life,
  );
}

RemotePageSnapshot? storePageOf(
  PageContent content,
  RemoteStrategyShell shell,
  StoreRowsConverted rows,
) {
  final page = content.page;
  if (page is! LivePage) return null;
  final shown = switch (content.content) {
    final ContentShown shown => shown,
    ContentNotRead() => null,
  };
  final strategyPublicId = shell.header.publicId;
  final drawn = _pageOf(page, shell.header.updatedAt);
  if (shown == null) {
    return RemotePageSnapshot(
      page: drawn,
      content: RemotePageContent(
        revision: 0,
        createdAt: drawn.createdAt,
        updatedAt: drawn.createdAt,
      ),
      elements: const [],
      lineups: const [],
      assetsById: const {},
    );
  }
  return RemotePageSnapshot(
    page: drawn,
    content: switch (content.settings) {
      SettingsStored(row: final ReadablePageSettings row) => RemotePageContent(
          settings: row.settings?.toJson(),
          revision: row.revision,
          createdAt: _lifeOr(row, drawn.createdAt),
          updatedAt: _lifeOr(row, drawn.createdAt),
        ),
      SettingsStored() || NoSettingsStored() => RemotePageContent(
          revision: 0,
          createdAt: drawn.createdAt,
          updatedAt: drawn.createdAt,
        ),
    },
    elements: [
      for (final row in content.elements)
        if (rows.element(row, strategyPublicId) case final element?) element,
    ]..sortBySortIndex((element) => element.sortIndex),
    lineups: [
      for (final row in content.lineupGroups)
        if (rows.lineup(row) case final lineup?) lineup,
    ]..sortBySortIndex((lineup) => lineup.sortIndex),
    assetsById: {
      for (final MapEntry(key: id, value: asset) in shown.pictures.entries)
        id: RemoteImageAsset(
          publicId: id,
          provider: asset.provider,
          uploadStatus: asset.uploadStatus,
          fileExtension: asset.fileExtension,
          mimeType: asset.mimeType,
          width: asset.width,
          height: asset.height,
          byteSize: asset.byteSize,
          uploadedAt: asset.uploadedAt,
          url: asset.url,
          legacyStoragePath: asset.legacyStoragePath,
        ),
    },
  );
}
