import 'package:collection/collection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/cloud_payload_upgrade.dart';
import 'package:icarus/collab/collab_models.dart' as app;
import 'package:icarus/collab/field_merge.dart' as app;
import 'package:icarus_library/icarus_library.dart' as store;

const _json = DeepCollectionEquality();

final _elementData = <String, Object?>{
  'id': 'jett',
  'elementType': 'agent',
  'position': {'x': 1.5, 'y': 2.0},
};

final _lineupData = <String, Object?>{'id': 'g1', 'links': <Object?>[]};

const _settings = {
  'agentSize': 1.25,
  'abilitySize': 0.75,
  'useNeutralTeamColors': true,
};

const _palette = {
  'base': '#101010',
  'detail': '#202020',
  'highlight': '#303030',
};

final _storeElement = store.ElementPayload(
  kind: store.ElementKind.agent,
  payloadVersion: 2,
  data: _elementData,
);

final _wireElement = {
  'kind': 'agent',
  'payloadVersion': 2,
  'data': _elementData,
};

final _storeLineup = store.LineupGroupPayload(
  payloadVersion: 1,
  data: _lineupData,
);

final _wireLineup = {
  'kind': 'lineups',
  'payloadVersion': 1,
  'data': _lineupData,
};

const _storeSettings = store.PageSettings(
  agentSize: 1.25,
  abilitySize: 0.75,
  useNeutralTeamColors: true,
);

const _storePalette = store.ThemePalette(
  base: '#101010',
  detail: '#202020',
  highlight: '#303030',
);

const _mergeFields = ['position', '@sortIndex', 'caption'];

const _mergeBase = <String, Object?>{
  'position': {'x': 1.0, 'y': 1.0},
  '@sortIndex': 3,
};

final _cases = <String, (Map<String, Object?>, store.StrategyOp)>{
  'strategy.patch without fields': (
    {
      'opId': 'op',
      'type': 'strategy.patch',
      'payload': <String, Object?>{},
      'expectedStrategyRevision': 4,
    },
    const store.StrategyPatchOp(opId: 'op', expectedStrategyRevision: 4),
  ),
  'strategy.patch setting every field': (
    {
      'opId': 'op',
      'type': 'strategy.patch',
      'payload': {
        'name': 'Retake B',
        'mapData': 'bind',
        'themeProfileId': 'ember',
        'themeOverridePalette': _palette,
      },
      'expectedStrategyRevision': 4,
    },
    const store.StrategyPatchOp(
      opId: 'op',
      expectedStrategyRevision: 4,
      name: 'Retake B',
      mapData: 'bind',
      themeProfile: store.SetValue('ember'),
      themeOverridePalette: store.SetValue(_storePalette),
    ),
  ),
  'strategy.patch clearing the theme': (
    {
      'opId': 'op',
      'type': 'strategy.patch',
      'payload': {
        'clearThemeProfileId': true,
        'clearThemeOverridePalette': true,
      },
      'expectedStrategyRevision': 4,
    },
    const store.StrategyPatchOp(
      opId: 'op',
      expectedStrategyRevision: 4,
      themeProfile: store.ClearValue(),
      themeOverridePalette: store.ClearValue(),
    ),
  ),
  'page.add without optional fields': (
    {
      'opId': 'op',
      'type': 'page.add',
      'pagePublicId': 'p',
      'payload': <String, Object?>{},
      'sortIndex': 1,
      'expectedStrategyRevision': 4,
    },
    const store.PageAddOp(
      opId: 'op',
      pagePublicId: 'p',
      sortIndex: 1,
      expectedStrategyRevision: 4,
    ),
  ),
  'page.add with every field': (
    {
      'opId': 'op',
      'type': 'page.add',
      'pagePublicId': 'p',
      'payload': {
        'name': 'Page 2',
        'isAutoNamed': true,
        'settings': _settings,
        'isAttack': false,
      },
      'sortIndex': 1,
      'expectedStrategyRevision': 4,
      'copyContentFromPagePublicId': 'q',
    },
    const store.PageAddOp(
      opId: 'op',
      pagePublicId: 'p',
      sortIndex: 1,
      expectedStrategyRevision: 4,
      name: 'Page 2',
      isAutoNamed: true,
      settings: _storeSettings,
      isAttack: false,
      copyContentFromPagePublicId: 'q',
    ),
  ),
  'page.patch without fields': (
    {
      'opId': 'op',
      'type': 'page.patch',
      'pagePublicId': 'p',
      'payload': <String, Object?>{},
      'expectedPageRevision': 2,
    },
    const store.PagePatchOp(
      opId: 'op',
      pagePublicId: 'p',
      expectedPageRevision: 2,
    ),
  ),
  'page.patch with every field': (
    {
      'opId': 'op',
      'type': 'page.patch',
      'pagePublicId': 'p',
      'payload': {'name': 'Exec', 'isAutoNamed': false, 'isAttack': true},
      'expectedPageRevision': 2,
    },
    const store.PagePatchOp(
      opId: 'op',
      pagePublicId: 'p',
      expectedPageRevision: 2,
      name: 'Exec',
      isAutoNamed: false,
      isAttack: true,
    ),
  ),
  'page.delete': (
    {
      'opId': 'op',
      'type': 'page.delete',
      'pagePublicId': 'p',
      'expectedStrategyRevision': 4,
    },
    const store.PageDeleteOp(
      opId: 'op',
      pagePublicId: 'p',
      expectedStrategyRevision: 4,
    ),
  ),
  'page.reorder': (
    {
      'opId': 'op',
      'type': 'page.reorder',
      'pagePublicId': 'p',
      'sortIndex': 0,
      'expectedStrategyRevision': 4,
    },
    const store.PageReorderOp(
      opId: 'op',
      pagePublicId: 'p',
      sortIndex: 0,
      expectedStrategyRevision: 4,
    ),
  ),
  'page.restore': (
    {'opId': 'op', 'type': 'page.restore', 'pagePublicId': 'p'},
    const store.PageRestoreOp(opId: 'op', pagePublicId: 'p'),
  ),
  'pageContent.patch': (
    {
      'opId': 'op',
      'type': 'pageContent.patch',
      'pagePublicId': 'p',
      'settings': _settings,
      'expectedPageContentRevision': 3,
    },
    const store.PageSettingsPatchOp(
      opId: 'op',
      pagePublicId: 'p',
      settings: _storeSettings,
      expectedPageSettingsRevision: 3,
    ),
  ),
  'element.add of a new element': (
    {
      'opId': 'op',
      'type': 'element.add',
      'elementPublicId': 'jett',
      'pagePublicId': 'p',
      'payload': _wireElement,
      'sortIndex': 5,
    },
    store.ElementAddOp(
      opId: 'op',
      elementPublicId: 'jett',
      pagePublicId: 'p',
      payload: _storeElement,
      sortIndex: 5,
    ),
  ),
  'element.add bringing one back': (
    {
      'opId': 'op',
      'type': 'element.add',
      'elementPublicId': 'jett',
      'pagePublicId': 'p',
      'payload': _wireElement,
      'sortIndex': 5,
      'expectedElementRevision': 7,
    },
    store.ElementAddOp(
      opId: 'op',
      elementPublicId: 'jett',
      pagePublicId: 'p',
      payload: _storeElement,
      sortIndex: 5,
      expectedElementRevision: 7,
    ),
  ),
  'element.patch without optional fields': (
    {
      'opId': 'op',
      'type': 'element.patch',
      'elementPublicId': 'jett',
      'expectedElementRevision': 7,
    },
    const store.ElementPatchOp(
      opId: 'op',
      elementPublicId: 'jett',
      expectedElementRevision: 7,
    ),
  ),
  'element.patch with every field and a live merge': (
    {
      'opId': 'op',
      'type': 'element.patch',
      'elementPublicId': 'jett',
      'expectedElementRevision': 7,
      'pagePublicId': 'p',
      'payload': _wireElement,
      'sortIndex': 2,
      'merge': {'fields': _mergeFields},
    },
    store.ElementPatchOp(
      opId: 'op',
      elementPublicId: 'jett',
      expectedElementRevision: 7,
      pagePublicId: 'p',
      payload: _storeElement,
      sortIndex: 2,
      merge: store.FieldMerge(fields: _mergeFields),
    ),
  ),
  'element.patch with an offline merge': (
    {
      'opId': 'op',
      'type': 'element.patch',
      'elementPublicId': 'jett',
      'expectedElementRevision': 7,
      'payload': _wireElement,
      'merge': {
        'fields': _mergeFields,
        'base': [
          {
            'field': 'position',
            'value': {'x': 1.0, 'y': 1.0},
          },
          {'field': '@sortIndex', 'value': 3},
          {'field': 'caption'},
        ],
      },
    },
    store.ElementPatchOp(
      opId: 'op',
      elementPublicId: 'jett',
      expectedElementRevision: 7,
      payload: _storeElement,
      merge: store.FieldMerge(fields: _mergeFields, base: _mergeBase),
    ),
  ),
  'element.delete checked': (
    {
      'opId': 'op',
      'type': 'element.delete',
      'elementPublicId': 'jett',
      'pagePublicId': 'p',
      'expectedElementRevision': 7,
    },
    const store.ElementDeleteOp(
      opId: 'op',
      elementPublicId: 'jett',
      pagePublicId: 'p',
      expectedElementRevision: 7,
    ),
  ),
  'element.delete last writer wins': (
    {
      'opId': 'op',
      'type': 'element.delete',
      'elementPublicId': 'jett',
      'pagePublicId': 'p',
      'expectedElementRevision': 7,
      'lastWriterWins': true,
    },
    const store.ElementDeleteOp(
      opId: 'op',
      elementPublicId: 'jett',
      pagePublicId: 'p',
      expectedElementRevision: 7,
      lastWriterWins: true,
    ),
  ),
  'element.reorder': (
    {
      'opId': 'op',
      'type': 'element.reorder',
      'elementPublicId': 'jett',
      'pagePublicId': 'p',
      'sortIndex': 9,
      'expectedElementRevision': 7,
    },
    const store.ElementReorderOp(
      opId: 'op',
      elementPublicId: 'jett',
      pagePublicId: 'p',
      sortIndex: 9,
      expectedElementRevision: 7,
    ),
  ),
  'lineup.add of a new group': (
    {
      'opId': 'op',
      'type': 'lineup.add',
      'lineupPublicId': 'g1',
      'pagePublicId': 'p',
      'payload': _wireLineup,
      'sortIndex': 0,
    },
    store.LineupGroupAddOp(
      opId: 'op',
      lineupPublicId: 'g1',
      pagePublicId: 'p',
      payload: _storeLineup,
      sortIndex: 0,
    ),
  ),
  'lineup.add bringing one back': (
    {
      'opId': 'op',
      'type': 'lineup.add',
      'lineupPublicId': 'g1',
      'pagePublicId': 'p',
      'payload': _wireLineup,
      'sortIndex': 0,
      'expectedLineupRevision': 3,
    },
    store.LineupGroupAddOp(
      opId: 'op',
      lineupPublicId: 'g1',
      pagePublicId: 'p',
      payload: _storeLineup,
      sortIndex: 0,
      expectedLineupRevision: 3,
    ),
  ),
  'lineup.patch without optional fields': (
    {
      'opId': 'op',
      'type': 'lineup.patch',
      'lineupPublicId': 'g1',
      'expectedLineupRevision': 3,
    },
    const store.LineupGroupPatchOp(
      opId: 'op',
      lineupPublicId: 'g1',
      expectedLineupRevision: 3,
    ),
  ),
  'lineup.patch with every field': (
    {
      'opId': 'op',
      'type': 'lineup.patch',
      'lineupPublicId': 'g1',
      'expectedLineupRevision': 3,
      'pagePublicId': 'p',
      'payload': _wireLineup,
      'sortIndex': 1,
      'merge': {
        'fields': ['links/k1'],
        'base': [
          {'field': 'links/k1', 'value': null},
        ],
      },
    },
    store.LineupGroupPatchOp(
      opId: 'op',
      lineupPublicId: 'g1',
      expectedLineupRevision: 3,
      pagePublicId: 'p',
      payload: _storeLineup,
      sortIndex: 1,
      merge: store.FieldMerge(
        fields: ['links/k1'],
        base: {'links/k1': null},
      ),
    ),
  ),
  'lineup.delete checked': (
    {
      'opId': 'op',
      'type': 'lineup.delete',
      'lineupPublicId': 'g1',
      'pagePublicId': 'p',
      'expectedLineupRevision': 3,
    },
    const store.LineupGroupDeleteOp(
      opId: 'op',
      lineupPublicId: 'g1',
      pagePublicId: 'p',
      expectedLineupRevision: 3,
    ),
  ),
  'lineup.delete last writer wins': (
    {
      'opId': 'op',
      'type': 'lineup.delete',
      'lineupPublicId': 'g1',
      'pagePublicId': 'p',
      'expectedLineupRevision': 3,
      'lastWriterWins': true,
    },
    const store.LineupGroupDeleteOp(
      opId: 'op',
      lineupPublicId: 'g1',
      pagePublicId: 'p',
      expectedLineupRevision: 3,
      lastWriterWins: true,
    ),
  ),
  'lineup.reorder': (
    {
      'opId': 'op',
      'type': 'lineup.reorder',
      'lineupPublicId': 'g1',
      'pagePublicId': 'p',
      'sortIndex': 2,
      'expectedLineupRevision': 3,
    },
    const store.LineupGroupReorderOp(
      opId: 'op',
      lineupPublicId: 'g1',
      pagePublicId: 'p',
      sortIndex: 2,
      expectedLineupRevision: 3,
    ),
  ),
};

void main() {
  test('the cases cover all fifteen op types', () {
    expect(
      {for (final (_, op) in _cases.values) op.type},
      store.OpType.values.toSet(),
    );
    expect(
      {for (final (wire, _) in _cases.values) wire['type']},
      {for (final type in store.OpType.values) type.wireName},
    );
  });

  for (final MapEntry(key: name, value: (wire, op)) in _cases.entries) {
    test('$name is sent in the shape the server takes and read back', () {
      expect(
        _json.equals(op.toJson(), wire),
        isTrue,
        reason: 'op     ${op.toJson()}\nserver $wire',
      );
      final decoded = switch (store.StrategyOp.decode(wire)) {
        store.Read(:final value) => value,
        store.CouldNotRead(:final problem) => fail(problem),
      };
      expect(decoded, op);
      expect(_json.equals(decoded.toJson(), wire), isTrue);
    });
  }

  test('the app re-exports the library op and merge types directly', () {
    expect(app.StrategyOp, store.StrategyOp);
    expect(app.FieldMerge, store.FieldMerge);
    expect(
      store.newestElementPayloadVersion,
      newestReadableCloudPayloadVersion,
    );
    expect(store.placeField, app.placeMergeField);
  });
}
