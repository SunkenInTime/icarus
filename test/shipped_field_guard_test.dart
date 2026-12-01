import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/providers/strategy_page.dart';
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

String _top(String keyPath) => keyPath.split(RegExp(r'[.\[]')).first;

void main() {
  test(
      'every key this build writes to the server is one the oldest shipped '
      'cloud build writes, or a later field the server keeps for it', () async {
    final pages = await _fixturePages();
    final written = <String, Set<String>>{};
    void wrote(String kind, Object? payload) =>
        written.putIfAbsent(kind, () => {}).addAll(_paths(_json(payload)));

    for (final item in [
      for (final page in pages) ...[
        ...page.agentData,
        ...page.abilityData,
        ...page.drawingData,
        ...page.textData,
        ...page.imageData,
        ...page.utilityData,
      ],
      ..._itemsWithEveryLaterField(),
    ]) {
      final envelope = localEnvelopeOf(item);
      wrote('element/${envelope.kind.name}', envelope.payload);
    }
    for (final page in pages) {
      for (final row in cloudLineupRows(page.lineUpGraph).rows) {
        wrote('lineups', row.payload['data']);
      }
      wrote('settings', page.settings.toJson());
    }

    final unknown = <String>[
      for (final MapEntry(:key, value: keys) in written.entries)
        for (final keyPath in keys.toList()..sort())
          if (!(shippedWrites[key]?.contains(keyPath) ?? false) &&
              !(key.startsWith('element/') &&
                  laterField(
                        ElementKind.named(key.substring('element/'.length))!,
                        _top(keyPath),
                      ) !=
                      null))
            '$key: $keyPath',
    ];
    expect(
      unknown,
      isEmpty,
      reason: '''
Builds already shipped rewrite these rows whole and drop keys they do not
know, so a teammate on one of them erases whatever a key above holds.
Register each element field with a level in convex/lib/elementFields.ts and
in laterElementFields (packages/icarus_library/lib/src/field_rules.dart);
tool/library_parity/field_rules.test.ts checks the two agree.
$_regenerate''',
    );
  });
}
