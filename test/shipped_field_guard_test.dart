import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/strategy/cloud_element_decoding.dart';
import 'package:icarus/strategy/cloud_page_rows.dart';
import 'package:icarus_library/icarus_library.dart'
    show ElementKind, laterField;
import 'package:path/path.dart' as path;

import 'shipped_writes_v5.dart';

const _regenerate = '''
The keys desktop-stable-v5.0.0+104 writes are in test/shipped_writes_v5.dart.
To make it again, from the repository root:
  out="\$PWD/test/shipped_writes_v5.dart"
  git worktree add --detach ../icarus-v5 desktop-stable-v5.0.0+104
  cp tool/field_baseline/v5_writes_test.dart ../icarus-v5/test/
  (cd ../icarus-v5 && fvm flutter pub get &&
    BASELINE_OUT="\$out" fvm flutter test test/v5_writes_test.dart)
  fvm dart format test/shipped_writes_v5.dart
  git worktree remove --force ../icarus-v5''';

Set<String> _paths(Object? value, [String at = '']) {
  final found = <String>{};
  switch (value) {
    case final Map<dynamic, dynamic> map:
      for (final MapEntry(:key, value: inner) in map.entries) {
        final here = at.isEmpty ? '$key' : '$at.$key';
        found
          ..add(here)
          ..addAll(_paths(inner, here));
      }
    case final List<dynamic> list:
      for (final item in list) {
        found.addAll(_paths(item, '$at[]'));
      }
  }
  return found;
}

Map<String, dynamic> _json(Object? value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

Future<List<StrategyPage>> _fixturePages() async {
  final archive = ZipDecoder().decodeBytes(await File(path.join(
    'test',
    'fixtures',
    'strategy_integrity',
    'canvas-compatibility-v97.ica',
  )).readAsBytes());
  final entry = archive.files.singleWhere(
    (file) => path.extension(file.name).toLowerCase() == '.json',
  );
  final strategy = jsonDecode(utf8.decode(entry.content as List<int>))
      as Map<String, dynamic>;
  return [
    for (final page in strategy['pages'] as List<dynamic>)
      await StrategyPage.fromJson(
        json: Map<String, dynamic>.from(page as Map),
        strategyID: 'guard',
        strategyName: 'Guard',
        isZip: true,
      ),
  ];
}

List<Object> _itemsWithEveryLaterField() => [
      PlacedAgent(
        id: 'captioned-agent',
        type: AgentType.jett,
        position: const Offset(1, 2),
      )..caption = 'caption',
      PlacedAbility(
        id: 'walled-ability',
        data: AgentData.agents[AgentType.harbor]!.abilities[1],
        position: const Offset(1, 2),
        wallPath: const [Offset(1, 2), Offset(3, 4)],
        rangeOpacityPercent: 25,
      )..caption = 'caption',
      PlacedText(id: 'captioned-text', position: const Offset(1, 2))
        ..caption = 'caption',
      PlacedImage(
        id: 'captioned-image',
        position: const Offset(1, 2),
        aspectRatio: 1,
        scale: 1,
        fileExtension: '.png',
        assetId: 'asset',
      )..caption = 'caption',
      PlacedUtility(
        id: 'door',
        type: UtilityType.customRectangle,
        position: const Offset(1, 2),
        mapDoor: 'door',
        isZone: true,
      )..caption = 'caption',
      PlacedViewConeAgent(
        id: 'cone-agent',
        type: AgentType.sova,
        position: const Offset(1, 2),
        presetType: UtilityType.viewCone90,
        visionElevation: 1,
      ),
      PlacedCircleAgent(
        id: 'circle-agent',
        type: AgentType.omen,
        position: const Offset(1, 2),
      ),
    ];

List<Object> _itemsOf(List<StrategyPage> pages) => [
      for (final page in pages) ...[
        ...page.agentData,
        ...page.abilityData,
        ...page.drawingData,
        ...page.textData,
        ...page.imageData,
        ...page.utilityData,
      ],
      ..._itemsWithEveryLaterField(),
    ];

Object? _awayFromDefaults(Object? json) => switch (json) {
      final bool on => !on,
      final num number => number + 1,
      final List<dynamic> list => [
          for (final item in list) _awayFromDefaults(item),
        ],
      final Map<dynamic, dynamic> map => <String, dynamic>{
          for (final MapEntry(:key, :value) in map.entries)
            '$key': key == 'data' ? value : _awayFromDefaults(value),
        },
      _ => json,
    };

String _top(String keyPath) => keyPath.split(RegExp(r'[.\[]')).first;

typedef _Samples = ({
  Map<String, Set<String>> written,
  Map<String, Set<String>> models,
});

Future<_Samples> _samples() async {
  final pages = await _fixturePages();
  final written = <String, Set<String>>{};
  final models = <String, Set<String>>{};
  void add(Map<String, Set<String>> into, String kind, Object? json) =>
      into.putIfAbsent(kind, () => {}).addAll(_paths(_json(json)));

  for (final item in _itemsOf(pages)) {
    final envelope = localEnvelopeOf(item);
    final kind = 'element/${envelope.kind.name}';
    add(written, kind, envelope.payload);
    add(
        models,
        kind,
        switch (item) {
          final DrawingElement drawing =>
            (jsonDecode(DrawingProvider.objectToJson([drawing])) as List).first,
          final PlacedAgentNode agent => agent.toJson(),
          final PlacedAbility ability => ability.toJson(),
          final PlacedText text => text.toJson(),
          final PlacedImage image => image.toJson(),
          final PlacedUtility utility => utility.toJson(),
          _ => throw ArgumentError.value(item, 'item', 'not a canvas element'),
        });
  }
  for (final page in pages) {
    for (final row in cloudLineupRows(page.lineUpGraph).rows) {
      add(written, 'lineups', row.payload['data']);
      add(models, 'lineups', row.payload['data']);
    }
    add(written, 'settings', page.settings.toJson());
    add(models, 'settings', page.settings.toJson());
  }
  return (written: written, models: models);
}

const _notWrittenToTheServer = {
  'PlacedWidget',
  'LineUp',
  'LineUpItem',
  'LineUpGroup',
};

const _writerLandsAt = <String, List<(String, String)>>{
  'PlacedAgent': [('element/agent', '')],
  'PlacedViewConeAgent': [('element/agent', '')],
  'PlacedCircleAgent': [('element/agent', '')],
  'PlacedAbility': [('element/ability', '')],
  'AbilityVisualState': [('element/ability', 'visualState.')],
  'PlacedText': [('element/text', '')],
  'PlacedImage': [('element/image', '')],
  'PlacedUtility': [('element/utility', '')],
  'FreeDrawing': [('element/drawing', '')],
  'BoundingBox': [('element/drawing', 'boundingBox.')],
  'LineUpOrigin': [('lineups', 'origins[].')],
  'LineUpLanding': [('lineups', 'landings[].')],
  'LineUpLink': [('lineups', 'links[].')],
  'SimpleImageData': [('lineups', 'links[].images[].')],
  'StrategySettings': [('settings', '')],
};

const _handWrittenWriters = <String, Set<String>>{
  'drawing FreeDrawing': {'type', '...element.toJson()'},
  'drawing Line': {
    'type',
    'colorValue',
    'thickness',
    'isDotted',
    'hasArrow',
    'id',
    'boundingBox',
    'lineStart',
    'lineEnd',
    'showTraversalTime',
    'traversalSpeedProfile',
  },
  'drawing RectangleDrawing': {
    'type',
    'colorValue',
    'thickness',
    'isDotted',
    'hasArrow',
    'id',
    'boundingBox',
    'start',
    'end',
  },
  'drawing EllipseDrawing': {
    'type',
    'colorValue',
    'thickness',
    'isDotted',
    'hasArrow',
    'id',
    'boundingBox',
    'start',
    'end',
  },
  'agent PlacedAgent': {'kind', r'..._$PlacedAgentToJson(this)'},
  'agent PlacedViewConeAgent': {
    'kind',
    r'..._$PlacedViewConeAgentToJson(this)',
  },
  'agent PlacedCircleAgent': {'kind', r'..._$PlacedCircleAgentToJson(this)'},
};

String _source(String file) =>
    File(file).readAsStringSync().replaceAll('\r\n', '\n');

Set<String> _writes(String body) => {
      for (final match in RegExp(r"'(\w+)':").allMatches(body)) match[1]!,
      for (final match in RegExp(r'(\.\.\.\S+?\))[,\n]').allMatches(body))
        match[1]!,
    };

Map<String, Set<String>> _generatedWriters() {
  final writers = <String, Set<String>>{};
  final start = RegExp(r'Map<String, dynamic> _\$(\w+)ToJson\(');
  for (final file in Directory('lib').listSync(recursive: true)) {
    if (file is! File || !file.path.endsWith('.g.dart')) continue;
    final text = _source(file.path);
    for (final match in start.allMatches(text)) {
      final end = text.indexOf('\n    };\n', match.end);
      writers[match[1]!] = {
        for (final key
            in RegExp(r"'(\w+)':").allMatches(text.substring(match.end, end)))
          key[1]!,
      };
    }
  }
  return writers;
}

Map<String, Set<String>> _handWrittenFound() {
  final found = <String, Set<String>>{};
  final drawings = _source('lib/providers/drawing_provider.dart');
  final from = drawings.indexOf(
      'static Map<String, dynamic> _serializeDrawingElement(DrawingElement');
  final to = drawings.indexOf('throw UnsupportedError(', from);
  final arms = drawings.substring(from, to).split('if (element is ').skip(1);
  for (final arm in arms) {
    found['drawing ${arm.substring(0, arm.indexOf(')'))}'] = _writes(arm);
  }
  final placed = _source('lib/const/placed_classes.dart');
  for (final match in RegExp(
    r'class (\w+) extends PlacedAgentNode \{.*?Map<String, dynamic> toJson\(\) => <String, dynamic>\{(.*?)\};',
    dotAll: true,
  ).allMatches(placed)) {
    found['agent ${match[1]}'] = _writes(match[2]!);
  }
  return found;
}

void main() {
  late final _Samples samples;
  setUpAll(() async => samples = await _samples());

  test(
      'every key this build writes to an element is one the oldest shipped '
      'cloud build writes, or a later field the server keeps for it', () {
    final unknown = <String>[
      for (final MapEntry(:key, value: keys) in samples.written.entries)
        if (key.startsWith('element/'))
          for (final keyPath in keys.toList()..sort())
            if (!(shippedWrites[key]?.contains(keyPath) ?? false) &&
                laterField(
                      ElementKind.named(key.substring('element/'.length))!,
                      _top(keyPath),
                    ) ==
                    null)
              '$key: $keyPath',
    ];
    expect(
      unknown,
      isEmpty,
      reason: """
Builds already shipped rewrite these rows whole and drop keys they do not
know, so a teammate on one of them erases whatever a key above holds.
Register each element field with a level in convex/lib/elementFields.ts and
in laterElementFields (packages/icarus_library/lib/src/field_rules.dart);
tool/library_parity/field_rules.test.ts checks the two agree.
$_regenerate""",
    );
  });

  test(
      'every key this build writes to a lineup or page settings is one the '
      'oldest shipped cloud build writes', () {
    final unknown = <String>[
      for (final key in ['lineups', 'settings'])
        for (final keyPath in samples.written[key]!.toList()..sort())
          if (!shippedWrites[key]!.contains(keyPath)) '$key: $keyPath',
    ];
    expect(
      unknown,
      isEmpty,
      reason: """
Builds already shipped rewrite a lineup item or a page's settings whole, and
would drop each key above. There is no later-field registry for lineups or
page settings yet; adding one is a server change to bring to Dara before the
key ships.
$_regenerate""",
    );
  });

  test(
      'the sample writes every key a generated writer can emit, so a key '
      'written only when set cannot hide from the checks above', () {
    final writers = _generatedWriters();
    expect(
      writers.keys.toSet().difference({
        ..._writerLandsAt.keys,
        ..._notWrittenToTheServer,
      }),
      isEmpty,
      reason: 'Name each new generated writer in _writerLandsAt with where '
          'its keys land in what this build writes, or in '
          '_notWrittenToTheServer.',
    );
    final missing = <String>[
      for (final MapEntry(key: model, value: places) in _writerLandsAt.entries)
        for (final (kind, prefix) in places)
          for (final key in writers[model]!.toList()..sort())
            if (!samples.models[kind]!.contains('$prefix$key'))
              '$model.$key (in $kind at $prefix$key)',
    ];
    expect(
      missing,
      isEmpty,
      reason: 'Give the sample in _itemsWithEveryLaterField a value for each '
          'key above, so the checks above see it.',
    );
  });

  test(
      'the hand-written writers write exactly the keys listed here; a key '
      'they write only when set is seen by no other check', () {
    expect(
      _handWrittenFound(),
      _handWrittenWriters,
      reason: 'A hand-written writer changed. List its keys in '
          '_handWrittenWriters, and give the sample in '
          '_itemsWithEveryLaterField a value for any key it writes only '
          'when set, so the checks above see it.',
    );
  });

  test(
      'an item copied from its last read keeps every field, or the next live '
      'answer would put that field back to its default for everyone', () async {
    for (final item in _itemsOf(await _fixturePages())) {
      final envelope = localEnvelopeOf(item);
      final kind = envelope.kind.name;
      final written = _json(envelope.payload);
      for (final data in [
        written,
        _awayFromDefaults(written) as Map<String, dynamic>,
      ]) {
        final decoded = readCloudElement(kind, data) as DrawnCloudElement;
        final copied = readForCanvas(RemoteElement(
          publicId: envelope.publicId,
          strategyPublicId: 'guard',
          pagePublicId: 'guard',
          elementType: kind,
          payload: {'kind': kind, 'data': data},
          sortIndex: 0,
          revision: 1,
          deleted: false,
        )) as DrawnCloudElement;
        expect(
          _json(localEnvelopeOf(copied.item).payload),
          _json(localEnvelopeOf(decoded.item).payload),
          reason: 'copying ${item.runtimeType}',
        );
      }
    }
  });
}
