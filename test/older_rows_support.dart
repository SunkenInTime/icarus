import 'dart:convert';
import 'dart:math' show Random;

import 'package:flutter/painting.dart' show Offset;
import 'package:icarus/collab/cloud_media_models.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/strategy/cloud_element_decoding.dart';
import 'package:icarus/strategy/cloud_page_rows.dart' show localEnvelopeOf;

Map<String, dynamic> writtenRow(Object item) => cloudElementPayload(
      kind: localEnvelopeOf(item).kind.name,
      data: localEnvelopeOf(item).payload,
    );

Map<String, Map<String, dynamic>> currentElementRows() {
  final omen = AgentData.agents[AgentType.omen]!;
  return {
    'agent': writtenRow(PlacedAgent(
      id: 'row',
      type: AgentType.jett,
      position: const Offset(400, 300),
    )),
    'view cone agent': writtenRow(PlacedViewConeAgent(
      id: 'row',
      type: AgentType.sova,
      position: const Offset(500, 300),
      presetType: UtilityType.viewCone90,
      rotation: 0.5,
      length: 40,
    )),
    'ability': writtenRow(PlacedAbility(
      id: 'row',
      data: omen.abilities[2],
      position: const Offset(400, 400),
      rotation: 0.3,
    )),
    'paranoia': writtenRow(PlacedAbility(
      id: 'row',
      data: omen.abilities[1],
      position: const Offset(610, 340),
      rotation: 0.7,
    )),
    'line': writtenRow(Line(
      id: 'row',
      lineStart: const Offset(100, 100),
      lineEnd: const Offset(200, 120),
      colorValue: 0xFFFFFFFF,
      isDotted: false,
      hasArrow: true,
    )),
    'rectangle': writtenRow(RectangleDrawing(
      id: 'row',
      start: const Offset(100, 100),
      end: const Offset(220, 160),
      colorValue: 0xFF22C55E,
      isDotted: true,
      hasArrow: false,
    )),
    'free drawing': writtenRow(FreeDrawing(
      id: 'row',
      listOfPoints: const [Offset(10, 10), Offset(40, 30), Offset(80, 35)],
      colorValue: 0xFFEF4444,
      isDotted: false,
      hasArrow: false,
    )),
    'text': writtenRow(PlacedText(id: 'row', position: const Offset(30, 40))
      ..text = 'B main'
      ..markSizeAsWorld()),
    'image': writtenRow(PlacedImage(
      id: 'row',
      position: const Offset(200, 220),
      aspectRatio: 1.5,
      scale: 120,
      fileExtension: '.png',
    )..markSizeAsWorld()),
    'utility': writtenRow(PlacedUtility(
      id: 'row',
      type: UtilityType.spike,
      position: const Offset(300, 260),
    )),
    'custom circle': writtenRow(PlacedUtility(
      id: 'row',
      type: UtilityType.customCircle,
      position: const Offset(410, 270),
      customDiameter: 14,
    )),
  };
}

Map<String, dynamic> legacyTextRow() => cloudElementPayload(
      kind: 'text',
      data: {
        ...(PlacedText(id: 'row', position: const Offset(30, 40))
              ..text = 'B main')
            .toJson(),
        'elementType': 'text',
      },
    );

Map<String, dynamic> legacyImageRow() => cloudElementPayload(
      kind: 'image',
      data: {
        ...cloudImagePayloadFromPlacedImage(PlacedImage(
          id: 'row',
          position: const Offset(200, 220),
          aspectRatio: 1.5,
          scale: 120,
          fileExtension: '.png',
        )),
        'elementType': 'image',
      },
    );

List<List<Object>> keysIn(Object? json, [List<Object> at = const []]) =>
    switch (json) {
      Map() => [
          for (final MapEntry(:key, :value) in json.entries) ...[
            [...at, key as Object],
            ...keysIn(value, [...at, key]),
          ],
        ],
      List() => [
          for (final (index, value) in json.indexed)
            ...keysIn(value, [...at, index]),
        ],
      _ => const [],
    };

Object? without(Object? json, List<Object> path) {
  final copy = jsonDecode(jsonEncode(json));
  Object? at = copy;
  for (final step in path.take(path.length - 1)) {
    at = at is Map ? at[step] : (at as List)[step as int];
  }
  (at as Map).remove(path.last);
  return copy;
}

bool samePath(List<Object> a, List<Object> b) =>
    a.length == b.length &&
    [for (final (index, step) in a.indexed) step == b[index]]
        .every((same) => same);

Type? _readAs(Map<String, dynamic> payload) => switch (payload) {
      {'kind': final String kind, 'data': final Map<String, dynamic> data} =>
        switch (readCloudElement(kind, data)) {
          DrawnCloudElement(:final item) => item.runtimeType,
          _ => null,
        },
      _ => null,
    };

bool Function(Map<String, dynamic>) elementReadsAs(
  Map<String, dynamic> current,
) =>
    (payload) => _readAs(payload) == _readAs(current);

List<List<Object>> droppable(
  Map<String, dynamic> payload,
  bool Function(Map<String, dynamic>) reads,
) =>
    [
      for (final path in keysIn(payload['data'], const ['data']))
        if (reads(without(payload, path)! as Map<String, dynamic>)) path,
    ];

Map<String, dynamic> dropping(
  Map<String, dynamic> payload,
  Iterable<List<Object>> paths,
  int? version,
) {
  Object? current = payload;
  for (final path in paths) {
    if (keysIn(current).any((at) => samePath(at, path))) {
      current = without(current, path);
    }
  }
  return {
    ...current! as Map<String, dynamic>,
    if (version != null) 'payloadVersion': version,
  };
}

CloudPayload _olderBuildWrote(String kind, Map<String, dynamic> data) => {
      ...cloudElementPayload(kind: kind, data: {...data, 'elementType': kind}),
      'payloadVersion': 1,
    };

final Map<String, CloudPayload> olderShapesToEdit = {
  'text': _olderBuildWrote(
    'text',
    (PlacedText(id: 'row', position: const Offset(30, 40))..text = 'B main')
        .toJson(),
  ),
  'image': _olderBuildWrote(
    'image',
    cloudImagePayloadFromPlacedImage(PlacedImage(
      id: 'row',
      position: const Offset(200, 220),
      aspectRatio: 1.5,
      scale: 120,
      fileExtension: '.png',
    )),
  ),
  'paranoia': _olderBuildWrote(
    'ability',
    PlacedAbility(
      id: 'row',
      data: AgentData.agents[AgentType.omen]!.abilities[1],
      position: const Offset(610, 340),
      rotation: 0.7,
    ).toJson(),
  ),
  'circle': _olderBuildWrote(
    'utility',
    PlacedUtility(
      id: 'row',
      type: UtilityType.customCircle,
      position: const Offset(410, 270),
      customDiameter: 14,
    ).toJson(),
  ),
};

final Map<String, Object?> oldQueueWritesOnMainForTheEdit = {
  'text': jsonDecode(
    r'{"payload":{"kind":"text","payloadVersion":1,"data":{"id":"row","isDeleted":false,"position":{"dx":300.0,"dy":400.0},"text":"B main","size":171.29629629629628,"fontSize":14.814814814814815,"sizeVersion":1,"tagColorValue":null,"elementType":"text"}},"mergeFields":["fontSize","position","size","sizeVersion"],"mergeBase":{"fontSize":16.0,"position":{"dx":30.0,"dy":40.0},"size":185.0,"sizeVersion":null},"sortIndex":0,"expectedRevision":1}',
  ),
  'image': jsonDecode(
    r'{"payload":{"kind":"image","payloadVersion":1,"data":{"id":"row","isDeleted":false,"position":{"dx":300.0,"dy":400.0},"aspectRatio":1.5,"fileExtension":".png","scale":111.1111111111111,"sizeVersion":1,"tagColorValue":null,"elementType":"image"}},"mergeFields":["position","scale","sizeVersion"],"mergeBase":{"position":{"dx":200.0,"dy":220.0},"scale":120.0,"sizeVersion":null},"sortIndex":0,"expectedRevision":1}',
  ),
  'paranoia': jsonDecode(
    r'{"payload":{"kind":"ability","payloadVersion":2,"data":{"id":"row","isDeleted":false,"position":{"dx":300.0,"dy":400.0},"data":{"type":"omen","index":1},"isAlly":true,"rotation":0.7,"length":0.0,"lineUpID":null,"visualState":{"showRangeOutline":true,"showRangeFill":true,"showInnerOutline":true,"showInnerFill":true,"showVisionCone":true},"armLengthsMeters":[10.0,10.0,10.0,10.0],"elementType":"ability"}},"mergeFields":["position"],"mergeBase":{"position":{"dx":608.6089049338146,"dy":319.1335740072202}},"sortIndex":0,"expectedRevision":1}',
  ),
  'circle': jsonDecode(
    r'{"payload":{"kind":"utility","payloadVersion":3,"data":{"id":"row","isDeleted":false,"position":{"dx":300.0,"dy":400.0},"type":"customCircle","rotation":0.0,"length":0.0,"angle":0.0,"visionElevation":null,"customDiameter":14.0,"customWidth":null,"customLength":null,"customColorValue":null,"customOpacityPercent":null,"isAlly":true,"elementType":"utility"}},"mergeFields":["position"],"mergeBase":{"position":{"dx":-76.88327316486169,"dy":-216.8832731648617}},"sortIndex":0,"expectedRevision":1}',
  ),
  'settings': jsonDecode(
    r'{"payload":{"settings":{"agentSize":40.0,"abilitySize":25.0,"useNeutralTeamColors":false}},"expectedRevision":1}',
  ),
};

final Map<String, Object?> storeWritesOnMainForTheEdit = {
  'text': jsonDecode(
    r'{"type":"element.patch","elementPublicId":"row","pagePublicId":"p1","payload":{"kind":"text","payloadVersion":1,"data":{"id":"row","isDeleted":false,"position":{"dx":300.0,"dy":400.0},"text":"B main","size":171.29629629629628,"fontSize":14.814814814814815,"sizeVersion":1,"tagColorValue":null,"elementType":"text"}},"sortIndex":60,"expectedElementRevision":1,"merge":{"fields":["fontSize","position","size","sizeVersion"],"base":[{"field":"fontSize","value":16.0},{"field":"position","value":{"dx":30.0,"dy":40.0}},{"field":"size","value":185.0},{"field":"sizeVersion","value":null}]}}',
  ),
  'image': jsonDecode(
    r'{"type":"element.patch","elementPublicId":"row","pagePublicId":"p1","payload":{"kind":"image","payloadVersion":1,"data":{"id":"row","isDeleted":false,"position":{"dx":300.0,"dy":400.0},"aspectRatio":1.5,"fileExtension":".png","scale":111.1111111111111,"sizeVersion":1,"tagColorValue":null,"elementType":"image"}},"sortIndex":60,"expectedElementRevision":1,"merge":{"fields":["position","scale","sizeVersion"],"base":[{"field":"position","value":{"dx":200.0,"dy":220.0}},{"field":"scale","value":120.0},{"field":"sizeVersion","value":null}]}}',
  ),
  'paranoia': jsonDecode(
    r'{"type":"element.patch","elementPublicId":"row","pagePublicId":"p1","payload":{"kind":"ability","payloadVersion":2,"data":{"id":"row","isDeleted":false,"position":{"dx":300.0,"dy":400.0},"data":{"type":"omen","index":1},"isAlly":true,"rotation":0.7,"length":0.0,"lineUpID":null,"visualState":{"showRangeOutline":true,"showRangeFill":true,"showInnerOutline":true,"showInnerFill":true,"showVisionCone":true},"armLengthsMeters":[10.0,10.0,10.0,10.0],"elementType":"ability"}},"sortIndex":60,"expectedElementRevision":1,"merge":{"fields":["position"],"base":[{"field":"position","value":{"dx":608.6089049338146,"dy":319.1335740072202}}]}}',
  ),
  'circle': jsonDecode(
    r'{"type":"element.patch","elementPublicId":"row","pagePublicId":"p1","payload":{"kind":"utility","payloadVersion":3,"data":{"id":"row","isDeleted":false,"position":{"dx":300.0,"dy":400.0},"type":"customCircle","rotation":0.0,"length":0.0,"angle":0.0,"visionElevation":null,"customDiameter":14.0,"customWidth":null,"customLength":null,"customColorValue":null,"customOpacityPercent":null,"isAlly":true,"elementType":"utility"}},"sortIndex":60,"expectedElementRevision":1,"merge":{"fields":["position"],"base":[{"field":"position","value":{"dx":-76.88327316486169,"dy":-216.8832731648617}}]}}',
  ),
  'settings': jsonDecode(
    r'{"type":"pageContent.patch","pagePublicId":"p1","settings":{"agentSize":40.0,"abilitySize":25.0,"useNeutralTeamColors":false},"expectedPageContentRevision":1}',
  ),
};

Map<String, dynamic> lineupGroupData(String id) => {
      'id': 'link-$id',
      'origins': [
        {
          'id': id,
          'agent': {
            'id': 'agent-$id',
            'isDeleted': false,
            'position': {'dx': 10.0, 'dy': 20.0},
            'type': 'sova',
            'isAlly': true,
            'state': 'none',
            'kind': 'plain',
            'lineUpID': id,
          },
        },
      ],
      'landings': [
        {
          'id': 'landing-$id',
          'ability': {
            'id': 'ability-$id',
            'isDeleted': false,
            'position': {'dx': 30.0, 'dy': 40.0},
            'data': {'type': 'sova', 'index': 1},
            'isAlly': true,
            'rotation': 0.0,
            'length': 0.0,
            'lineUpID': id,
          },
        },
      ],
      'links': [
        {
          'id': 'link-$id',
          'originId': id,
          'landingId': 'landing-$id',
          'name': '',
          'youtubeLink': '',
          'notes': 'a lineup',
          'images': <Object?>[],
        },
      ],
    };

Map<String, Object?> oldQueueOpShape(StrategyOp op) => jsonDecode(jsonEncode(
      switch (op) {
        ElementPatchOp(
          :final payload,
          :final merge,
          :final sortIndex,
          :final expectedElementRevision
        ) =>
          {
            'payload': payload?.toJson(),
            'mergeFields': merge?.fields,
            'mergeBase': merge?.base?.toJson(),
            'sortIndex': sortIndex,
            'expectedRevision': expectedElementRevision,
          },
        PageSettingsPatchOp(
          :final settings,
          :final expectedPageSettingsRevision
        ) =>
          {
            'payload': {'settings': settings.toJson()},
            'expectedRevision': expectedPageSettingsRevision,
          },
        _ => {'op': op.runtimeType.toString()},
      },
    )) as Map<String, Object?>;

Map<String, Object?> storeOpShape(Object? json) =>
    Map<String, Object?>.from(jsonDecode(jsonEncode(json)) as Map)
      ..remove('opId');

List<List<Object>> _mapsIn(Object? json, List<Object> at) => switch (json) {
      Map() => [
          at,
          for (final MapEntry(:key, :value) in json.entries)
            ..._mapsIn(value, [...at, key as Object]),
        ],
      List() => [
          for (final (index, value) in json.indexed)
            ..._mapsIn(value, [...at, index]),
        ],
      _ => const [],
    };

({Map<String, dynamic> row, String at}) withAFieldFromANewerBuild(
  Map<String, dynamic> payload,
  Random random,
) {
  final copy = jsonDecode(jsonEncode(payload)) as Map<String, dynamic>;
  final maps = _mapsIn(copy['data'], const ['data']);
  final path = maps[random.nextInt(maps.length)];
  Object? at = copy;
  for (final step in path) {
    at = at is Map ? at[step] : (at as List)[step as int];
  }
  (at as Map)['fromANewerBuild'] = random.nextInt(100);
  return (row: copy, at: path.skip(1).join('.'));
}
