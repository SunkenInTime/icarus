import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/replay/replay_document.dart';
import 'package:icarus/replay/replay_frame.dart';
import 'package:icarus/replay/replay_map_projection.dart';
import 'package:icarus/view_cone/vision_occluders.dart';

Uint8List _encodeIcrp(Map<String, dynamic> json) {
  final jsonBytes = utf8.encode(jsonEncode(json));
  final padded = (12 + jsonBytes.length + 7) & ~7;
  final out = Uint8List(padded);
  out[0] = 0x49;
  out[1] = 0x43;
  out[2] = 0x52;
  out[3] = 0x50;
  ByteData.sublistView(out, 0, 12)
    ..setUint32(4, 1, Endian.little)
    ..setUint32(8, jsonBytes.length, Endian.little);
  out.setRange(12, 12 + jsonBytes.length, jsonBytes);
  return out;
}

void main() {
  test('indexed utility lookup preserves exact order with bounded, exiting, and unbounded utilities', () {
    final doc = ReplayDocument.fromBytes(_encodeIcrp({
      'match': {
        'id': 'm1',
        'mapPath': '/Game/Maps/Ascent/Ascent',
        'build': '10.0',
        'durationMs': 300000,
      },
      'players': [
        {
          'subject': 'p0',
          'agentId': '8e253930-4c05-31dd-1b6c-968525494517',
          'team': 'Red',
          'name': 'Omen',
        },
      ],
      'rounds': [
        {
          'index': 0,
          'startMs': 0,
          'endMs': 100000,
          'attackingTeam': 'Red',
        },
        {
          'index': 1,
          'startMs': 100000,
          'endMs': 200000,
          'attackingTeam': 'Red',
        },
      ],
      'kills': const [],
      'utility': [
        // Expired long ago
        {
          'id': 1,
          'classPath':
              '/Game/Characters/Wraith/S0/Ability_4/Zone_Wraith_4_Smoke.Zone_Wraith_4_Smoke_C',
          'owner': 'p0',
          'spawnMs': 1000,
          'endMs': 10000,
          'position': [1000.0, -2000.0, 100.0],
        },
        // Unbounded utility spawned early, still alive at t=150000
        {
          'id': 2,
          'classPath':
              '/Game/Characters/Wraith/S0/Ability_4/Zone_Wraith_4_Smoke.Zone_Wraith_4_Smoke_C',
          'owner': 'p0',
          'spawnMs': 2000,
          'position': [1100.0, -2000.0, 100.0],
        },
        // Exiting at t=150000 (endMs=149700, within 500ms exitMs)
        {
          'id': 3,
          'classPath':
              '/Game/Characters/Wraith/S0/Ability_4/Zone_Wraith_4_Smoke.Zone_Wraith_4_Smoke_C',
          'owner': 'p0',
          'spawnMs': 135000,
          'endMs': 149700,
          'position': [1200.0, -2000.0, 100.0],
        },
        // Active at t=150000
        {
          'id': 4,
          'classPath':
              '/Game/Characters/Wraith/S0/Ability_4/Zone_Wraith_4_Smoke.Zone_Wraith_4_Smoke_C',
          'owner': 'p0',
          'spawnMs': 140000,
          'endMs': 160000,
          'position': [1300.0, -2000.0, 100.0],
        },
        // Spawned in the future
        {
          'id': 5,
          'classPath':
              '/Game/Characters/Wraith/S0/Ability_4/Zone_Wraith_4_Smoke.Zone_Wraith_4_Smoke_C',
          'owner': 'p0',
          'spawnMs': 160000,
          'endMs': 175000,
          'position': [1400.0, -2000.0, 100.0],
        },
      ],
      'vitals': const {},
      'blinds': const {},
      'doors': const [],
      'movement': const {},
    }));

    final builder = ReplayFrameBuilder(
      doc,
      ReplayMapProjection.forMap(MapValue.ascent),
    );
    final frame = builder.frameAt(150000, perspective: ReplayTeam.red);

    expect(
      frame.abilities.map((a) => a.id).toList(),
      ['replay-utility-2', 'replay-utility-4'],
    );
    expect(
      frame.effects.whereType<ReplayExit>().map((e) => e.ability.id).toList(),
      ['replay-utility-3'],
    );
  });

  test('standsInsideSmoke and CircleOccluder view culling match geometry', () {
    const frontSmoke = CircleOccluder(Offset(200, 0), 30);
    const backSmoke = CircleOccluder(Offset(-200, 0), 30);
    const origin = Offset.zero;
    const view = (heading: 0.0, spread: math.pi / 3);

    expect(standsInsideSmoke(origin, const [frontSmoke, backSmoke]), isFalse);
    expect(
      standsInsideSmoke(const Offset(210, 0), const [frontSmoke, backSmoke]),
      isTrue,
    );
    expect(frontSmoke.shadow(origin, 500, view: view), isNotNull);
    expect(backSmoke.shadow(origin, 500, view: view), isNull);
    expect(backSmoke.shadow(origin, 500), isNotNull);
  });
}
