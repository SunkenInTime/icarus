import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/collab/cloud_media_models.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:path/path.dart' as path;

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
        strategyID: 'baseline',
        isZip: true,
      ),
  ];
}

void main() {
  test('the keys this build writes to the server', () async {
    final pages = await _fixturePages();
    final written = <String, Set<String>>{};
    void wrote(String kind, Object? payload) =>
        written.putIfAbsent(kind, () => {}).addAll(_paths(_json(payload)));
    void wroteElement(String kind, Object? data) => wrote(
          'element/$kind',
          Map<String, dynamic>.from(data! as Map)
            ..putIfAbsent('elementType', () => kind),
        );

    final agents = [
      for (final page in pages) ...page.agentData,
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
    for (final agent in agents) {
      wroteElement('agent', agent.toJson());
    }
    for (final page in pages) {
      for (final ability in page.abilityData) {
        wroteElement('ability', ability.toJson());
      }
      for (final drawing in page.drawingData) {
        wroteElement(
          'drawing',
          (jsonDecode(DrawingProvider.objectToJson([drawing])) as List).first,
        );
      }
      for (final text in page.textData) {
        wroteElement('text', text.toJson());
      }
      for (final image in page.imageData) {
        wroteElement('image', cloudImagePayloadFromPlacedImage(image));
      }
      for (final utility in page.utilityData) {
        wroteElement('utility', utility.toJson());
      }
      for (final row in cloudLineupRows(page.lineUpGraph).rows) {
        wrote('lineups', row.payload['data']);
      }
      wrote('settings', page.settings.toJson());
    }
    wroteElement(
      'image',
      cloudImagePayloadFromPlacedImage(PlacedImage(
        id: 'image',
        position: const Offset(1, 2),
        aspectRatio: 1,
        scale: 1,
        fileExtension: '.png',
        assetId: 'asset',
      )),
    );

    final out = StringBuffer()
      ..writeln('const shippedWrites = <String, Set<String>>{');
    for (final kind in written.keys.toList()..sort()) {
      out.writeln("  '$kind': {");
      for (final key in written[kind]!.toList()..sort()) {
        out.writeln("    '$key',");
      }
      out.writeln('  },');
    }
    out.writeln('};');
    File(Platform.environment['BASELINE_OUT']!).writeAsStringSync('$out');
  });
}
