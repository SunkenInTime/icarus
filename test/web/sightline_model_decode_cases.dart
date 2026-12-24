@TestOn('browser')
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/view_cone/sightline_model_decode.dart';

Uint8List _gzip(String json) =>
    Uint8List.fromList(const GZipEncoder().encodeBytes(utf8.encode(json)));

String _model({
  String vertices = '[0, 0, 1.5, 10, -0.0, -0.25, 0, 10, 1e-7]',
  String triangles = '[0, 1, 2]',
  String standingTriangles = '[0]',
  String bandTop = 'null',
  String extra = '',
}) =>
    '{"version": 3, "map": "Bind", $extra'
    '"walls": [{"id": "w", "rings": [[0.1, -0.0, 3, -0, 5, 6]], '
    '"bands": [[0, $bandTop]]}], '
    '"ground": {"vertices": $vertices, "triangles":$triangles, '
    '"standingTriangles" : $standingTriangles}}';

Future<Map<String, dynamic>> _decodedAsOnTheUiThread(String json) async {
  final gzip = _gzip(json);
  final offThread = await decodeSightlineModelOffThread(gzip);
  expect(offThread, await decodeSightlineModel(gzip));
  return offThread;
}

Map<String, dynamic> _ground(Map<String, dynamic> model) =>
    model['ground'] as Map<String, dynamic>;

void main() {
  test('the worker hands the ground back as typed arrays', () async {
    final model = await _decodedAsOnTheUiThread(_model());
    expect(_ground(model)['vertices'], isA<Float64List>());
    expect(_ground(model)['triangles'], isA<Int32List>());
    expect(_ground(model)['standingTriangles'], isA<Int32List>());
  });

  test('negative zero keeps its sign', () async {
    final model = await _decodedAsOnTheUiThread(_model());
    final ring = model['walls'][0]['rings'][0] as List;
    expect((ring[1] as num).isNegative, isTrue);
    expect((ring[3] as num).isNegative, isTrue);
    final vertices = _ground(model)['vertices'] as Float64List;
    expect(vertices[4].isNegative, isTrue);
  });

  test('ground values a typed array cannot hold stay as they were written',
      () async {
    final model = await _decodedAsOnTheUiThread(_model(
      vertices: '[0, 0, null, 10, 0, 0, 0, 10, 0]',
      triangles: '[0, 1, 2.5]',
    ));
    expect(_ground(model)['vertices'], isNot(isA<Float64List>()));
    expect(_ground(model)['triangles'], [0, 1, 2.5]);
    expect(_ground(model)['standingTriangles'], isA<Int32List>());
  });

  test('a triangle index past 32 bits stays as it was written', () async {
    final model = await _decodedAsOnTheUiThread(
      _model(triangles: '[0, 1, 4294967296]'),
    );
    expect(_ground(model)['triangles'], [0, 1, 4294967296]);
    expect(_ground(model)['vertices'], isA<Float64List>());
  });

  test('a number too large for a double reads as it does on the UI thread',
      () async {
    final model = await _decodedAsOnTheUiThread(_model(bandTop: '1e309'));
    expect(model['walls'][0]['bands'][0][1], double.infinity);
    expect(_ground(model)['vertices'], isA<Float64List>());
  });

  test('a key elsewhere with a ground array\'s name keeps its own values',
      () async {
    final model = await _decodedAsOnTheUiThread(
      _model(extra: '"review": {"vertices": [7, 8, 9]}, '),
    );
    expect(model['review'], {
      'vertices': [7, 8, 9],
    });
    expect(_ground(model)['vertices'], isA<Float64List>());
    expect(_ground(model)['triangles'], isA<Int32List>());
  });

  test('a movement mesh hands back its detailed floor, not the coarse arrays',
      () async {
    final gzip = _gzip('{"vertices": [1, 2, 3], "triangles": [0, 0, 1, 2], '
        '"floorMesh": {"coordinateScale": 100, '
        '"vertices": [4, 5, 6.5], "triangles": [0, 3, 4, 5]}, "map": "split"}');
    final offThread = await decodeNavigationOffThread(gzip);
    expect(offThread, await decodeSightlineModel(gzip));
    expect(offThread['vertices'], isNot(isA<Float64List>()));
    expect(offThread['floorMesh']['vertices'], isA<Float64List>());
    expect(offThread['floorMesh']['triangles'], isA<Int32List>());
  });

  test('a model with no ground decodes', () async {
    expect(await _decodedAsOnTheUiThread('{"version": 1, "walls": []}'), {
      'version': 1,
      'walls': [],
    });
  });

  test('a damaged file fails as it does on the UI thread', () async {
    final gzip = _gzip(_model());
    gzip[gzip.length ~/ 2] ^= 0xff;
    await expectLater(
      decodeSightlineModelOffThread(gzip),
      throwsFormatException,
    );
    await expectLater(
      decodeSightlineModelOffThread(_gzip('[1, 2, 3]')),
      throwsFormatException,
    );
  });
}
