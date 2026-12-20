import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/canonical_json.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/strategy/canvas_shows.dart';
import 'package:icarus/strategy/cloud_page_rows.dart';
import 'package:icarus/strategy/strategy_page_models.dart';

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
      mapData: 'lotus',
    ),
    const StrategyPatchOp(
      opId: 'strategy-theme',
      expectedStrategyRevision: 7,
      themeProfile: SetValue('profile-custom'),
      themeOverridePalette: SetValue(
        ThemePalette(
          base: '#101820',
          detail: '#F2AA4C',
          highlight: '#FFFFFF',
        ),
      ),
    ),
    const StrategyPatchOp(
      opId: 'strategy-theme-cleared',
      expectedStrategyRevision: 7,
      mapData: 'ascent',
      themeProfile: ClearValue(),
      themeOverridePalette: ClearValue(),
    ),
  ];
}

void main() {
  test(
      'a drawing is sent as exactly the JSON its save writes, number types '
      'and field order included', () {
    for (final optionals in Optionals.values) {
      final page = generatedPage(
        id: _page,
        sortIndex: 0,
        optionals: optionals,
        isAttack: true,
      );
      for (final drawing in page.drawingData) {
        final saved = Map<String, dynamic>.from(
          (jsonDecode(DrawingProvider.objectToJson([drawing])) as List).single
              as Map,
        )..putIfAbsent('elementType', () => 'drawing');
        expect(
          jsonEncode(localEnvelopeOf(drawing).payload),
          jsonEncode(saved),
          reason: '${drawing.runtimeType} ${optionals.name}',
        );
      }
    }
  });

  test(
      'every op the canvas makes for the store round-trips as the op it was '
      'made as, so a save drops or doubles nothing', () {
    final ops = _everyOpTheCanvasMakes();
    final made = {
      for (final op in ops) (op.runtimeType, op.type),
    };
    expect(
      made.map((made) => made.$1).toSet(),
      containsAll([
        ElementAddOp,
        ElementPatchOp,
        ElementDeleteOp,
        LineupGroupAddOp,
        LineupGroupPatchOp,
        LineupGroupDeleteOp,
        PagePatchOp,
        PageSettingsPatchOp,
        StrategyPatchOp,
      ]),
    );
    expect(
      ops.whereType<ElementPatchOp>().map((op) => op.merge == null).toSet(),
      {true, false},
    );
    expect(
      ops
          .whereType<ElementAddOp>()
          .map((op) => op.expectedElementRevision)
          .toSet(),
      containsAll([null, 3]),
    );
    for (final op in ops) {
      final decoded = decodeStrategyOp(op.toJson());
      expect(
        decoded,
        op,
        reason: '${op.runtimeType} ${op.toJson()} read back as $decoded',
      );
      expect(
        cloudJsonEquivalent(decoded.toJson(), op.toJson()),
        isTrue,
        reason: '${op.runtimeType} ${op.toJson()} read back as '
            '${decoded.toJson()}',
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

  group('an item on the canvas against the row it was drawn from', () {
    final key = EntitySyncKey.element(_page, 'item');
    NormalizedEntity item(Object payload) => NormalizedEntity(
          key: key,
          overlayEntityType: ActivePageOverlayEntityType.element,
          payload: payload,
          sortIndex: 3,
          revision: 1,
          deleted: false,
        );
    Map<String, dynamic> drawn() => {
          'elementType': 'drawing',
          'data': {
            'id': 'item',
            'caption': 'hold here',
            'size': 2,
            'points': [
              {'dx': 10, 'dy': 20.5},
              {'dx': 30, 'dy': 40},
            ],
          },
        };
    void same(Object shown, {required bool expected}) {
      expect(unchangedOnCanvas(item(shown), item(drawn())), expected);
      expect(unchangedOnCanvas(item(drawn()), item(shown)), expected);
    }

    test('is unchanged when only the order of its fields differs', () {
      final data = drawn()['data'] as Map<String, dynamic>;
      same(
        {
          'data': {
            for (final name in data.keys.toList().reversed) name: data[name],
          },
          'elementType': 'drawing',
        },
        expected: true,
      );
    });

    test('is unchanged when a whole number is written as a decimal', () {
      final shown = drawn();
      (shown['data'] as Map<String, dynamic>)['size'] = 2.0;
      same(shown, expected: true);
    });

    test('is changed when a value inside a list differs', () {
      final shown = drawn();
      (((shown['data'] as Map)['points'] as List)[1] as Map)['dy'] = 41;
      same(shown, expected: false);
    });

    test('is changed when a list is shorter', () {
      final shown = drawn();
      ((shown['data'] as Map)['points'] as List).removeLast();
      same(shown, expected: false);
    });

    test('is changed when a field goes by another name', () {
      final shown = drawn();
      final data = shown['data'] as Map<String, dynamic>;
      data['label'] = data.remove('caption');
      same(shown, expected: false);
    });

    test('is changed when a field that is not at its default is missing', () {
      final shown = drawn();
      (shown['data'] as Map).remove('caption');
      same(shown, expected: false);
    });
  });
}
