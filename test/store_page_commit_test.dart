import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/canonical_json.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/strategy/canvas_shows.dart';
import 'package:icarus/strategy/cloud_page_rows.dart';
import 'package:icarus/strategy/store_page_commit.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus_library/icarus_library.dart' as store show StrategyOp;

import 'library_rows/generated_strategies.dart';

const _strategy = 'strategy-set';
const _page = 'page-attack';
final _memories = LineupGroupMemories(() {});

CanvasOf _canvas() {
  final page = generatedPage(
    id: _page,
    sortIndex: 0,
    optionals: Optionals.set,
    isAttack: true,
    lineups: sharedSpotLineups(_page),
  );
  return CanvasOf(
    strategyId: _strategy,
    pageId: _page,
    drawings: page.drawingData,
    agents: page.agentData,
    abilities: page.abilityData,
    texts: page.textData,
    images: page.imageData,
    utilities: page.utilityData,
    lineUpGraph: page.lineUpGraph,
    settings: page.settings,
    isAttack: page.isAttack,
    map: MapValue.lotus,
    themeProfileId: null,
    themeOverridePalette: null,
    unshown: UnshownCloudContent.none,
  );
}

Map<EntitySyncKey, NormalizedEntity> _local(
  CanvasOf canvas,
  Map<EntitySyncKey, NormalizedEntity> base,
) =>
    normalizedLocalEntities(
      _page,
      canvas,
      hydratedBaseKeys: base.keys,
      overlayKeys: () => const [],
      drawnWorkKeys: const [],
      knownSortIndex: (key) => base[key]?.sortIndex,
      restackedKeys: const {},
      storedPlaces: () => const {},
      heldDeletedKeys: const {},
      lineupGroupMemories: _memories,
    );

Map<String, dynamic> _changed(Object payload) {
  final changed = Map<String, dynamic>.from(decodeObject(payload));
  final data = changed['data'];
  if (data is Map) {
    changed['data'] = {...data, 'caption': 'moved here'};
  } else {
    changed['caption'] = 'moved here';
  }
  return changed;
}

List<StrategyOp> _everyOpTheCanvasMakes() {
  final canvas = _canvas();
  final adds = storeEditsOf(
    pageId: _page,
    local: _local(canvas, const {}),
    base: const {},
  );
  final drawn = {
    for (final edit in adds)
      if (edit.after case final after?)
        edit.key: NormalizedEntity(
          key: edit.key,
          overlayEntityType: after.overlayEntityType,
          payload: after.payload,
          sortIndex: after.sortIndex,
          revision: 3,
          deleted: false,
        ),
    const EntitySyncKey.pageDescriptor(_page): const NormalizedEntity(
      key: EntitySyncKey.pageDescriptor(_page),
      overlayEntityType: ActivePageOverlayEntityType.pageDescriptor,
      payload: {'isAttack': false},
      sortIndex: null,
      revision: 3,
      deleted: false,
    ),
    const EntitySyncKey.pageContent(_page): const NormalizedEntity(
      key: EntitySyncKey.pageContent(_page),
      overlayEntityType: ActivePageOverlayEntityType.pageContent,
      payload: {'settings': <String, dynamic>{}},
      sortIndex: null,
      revision: 3,
      deleted: false,
    ),
  };
  final local = _local(canvas, drawn);
  final keys = [
    for (final key in local.keys)
      if (key.kind == EntitySyncKeyKind.element ||
          key.kind == EntitySyncKeyKind.lineup)
        key,
  ];
  final changes = <StoreEdit>[];
  for (final change in [0, 1, 2, 3, 4]) {
    final base = {...drawn};
    final edited = {...local};
    for (final key in keys) {
      final entity = local[key]!;
      switch (change) {
        case 0:
          edited[key] = entity.copyWith(payload: _changed(entity.payload));
        case 1:
          base[key] = drawn[key]!.copyWith(mergeable: false);
          edited[key] = entity.copyWith(payload: _changed(entity.payload));
        case 2:
          edited[key] =
              entity.copyWith(sortIndex: (entity.sortIndex ?? 0) + 40);
        case 3:
          base[key] = drawn[key]!.copyWith(deleted: true);
        case 4:
          edited.remove(key);
      }
    }
    changes.addAll(storeEditsOf(pageId: _page, local: edited, base: base));
  }
  return [
    for (final edit in adds) edit.op,
    for (final edit in changes) edit.op,
    const StrategyPatchOp(
      opId: 'strategy-map',
      expectedStrategyRevision: 7,
      payload: {'mapData': 'lotus'},
    ),
    StrategyPatchOp(
      opId: 'strategy-theme',
      expectedStrategyRevision: 7,
      payload: {
        'themeProfileId': 'profile-custom',
        'themeOverridePalette': MapThemePalette(
          baseColorValue: 0xFF101820,
          detailColorValue: 0xFFF2AA4C,
          highlightColorValue: 0xFFFFFFFF,
        ).toJson(),
      },
    ),
    const StrategyPatchOp(
      opId: 'strategy-theme-cleared',
      expectedStrategyRevision: 7,
      payload: {
        'mapData': 'ascent',
        'clearThemeProfileId': true,
        'clearThemeOverridePalette': true,
      },
    ),
  ];
}

void main() {
  test(
      'every op the canvas makes for the store converts once and reads back '
      'as the op it was made as, so a save drops or doubles nothing', () {
    final ops = _everyOpTheCanvasMakes();
    final made = {
      for (final op in ops) (op.runtimeType, op.kind),
    };
    expect(
      made.map((made) => made.$1).toSet(),
      containsAll([
        ElementAddOp,
        ElementPatchOp,
        ElementDeleteOp,
        LineupAddOp,
        LineupPatchOp,
        LineupDeleteOp,
        PagePatchOp,
        PageContentPatchOp,
        StrategyPatchOp,
      ]),
    );
    expect(
      ops.whereType<ElementPatchOp>().map((op) => op.merge == null).toSet(),
      {true, false},
    );
    expect(
      ops.whereType<ElementAddOp>().map((op) => op.expectedRevision).toSet(),
      containsAll([null, 3]),
    );
    final converted = [for (final op in ops) storeOpOf(op)];
    for (final (index, op) in ops.indexed) {
      expect(
        converted[index],
        isNotNull,
        reason: '${op.runtimeType} ${op.toConvexJson()} did not convert: '
            '${store.StrategyOp.decode(op.toConvexJson())}',
      );
    }
    expect(
      [for (final op in converted) op!.opId],
      [for (final op in ops) op.opId],
    );
    for (final (index, op) in ops.indexed) {
      expect(
        cloudJsonEquivalent(converted[index]!.toJson(), op.toConvexJson()),
        isTrue,
        reason: '${op.runtimeType} ${op.toConvexJson()} read back as '
            '${converted[index]!.toJson()}',
      );
    }
  });

  test(
      'a row brought to the front goes above a stored row whose kind cannot '
      'be read', () {
    final canvas = _canvas();
    final text = EntitySyncKey.element(_page, canvas.texts.first.id);
    const unreadable = EntitySyncKey.element(_page, 'unreadable');
    final local = normalizedLocalEntities(
      _page,
      canvas,
      hydratedBaseKeys: [text],
      overlayKeys: () => const [],
      drawnWorkKeys: const [],
      knownSortIndex: (key) => key == text ? 50 : null,
      restackedKeys: {text},
      storedPlaces: () => {
        text: (kind: 'text', sortIndex: 50),
        unreadable: (kind: null, sortIndex: 900),
      },
      heldDeletedKeys: const {},
      lineupGroupMemories: _memories,
    );

    expect(local[text]!.sortIndex, greaterThan(900));
  });
}
