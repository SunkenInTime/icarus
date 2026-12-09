@TestOn('browser')
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/view_cone/sightline_model_decode.dart';

Uint8List _gzip(Object? json) => Uint8List.fromList(
    const GZipEncoder().encodeBytes(utf8.encode(jsonEncode(json))));

Map<String, dynamic> _model({
  List<Object?> vertices = const [0, 0, 1.5, 10, 0, -0.25, 0, 10, 1e-7],
  List<Object?> triangles = const [0, 1, 2],
  List<Object?> standingTriangles = const [0],
}) =>
    {
      'version': 3,
      'map': 'Bind',
      'walls': [
        {
          'id': 'w',
          'rings': [
            [0.1, -0.0, 3, 4, 5, 6]
          ],
          'bands': [
            [0, null]
          ],
        }
      ],
      'ground': {
        'vertices': vertices,
        'triangles': triangles,
        'standingTriangles': standingTriangles,
      },
    };

void main() {
  test('the worker decodes what the UI thread decodes', () async {
    final gzip = _gzip(_model());
    final offThread = await decodeSightlineModelOffThread(gzip);
    expect(offThread, await decodeSightlineModel(gzip));
    final ring = offThread['walls'][0]['rings'][0] as List;
    expect((ring[1] as num).isNegative, isTrue);
    final ground = offThread['ground'] as Map<String, dynamic>;
    expect(ground['vertices'], isA<Float64List>());
    expect(ground['triangles'], isA<Int32List>());
    expect(ground['standingTriangles'], isA<Int32List>());
  });

  test('ground values a typed array cannot hold stay as they were written',
      () async {
    final gzip = _gzip(_model(
      vertices: [0, 0, null, 10, 0, 0, 0, 10, 0],
      triangles: [0, 1, 2.5],
      standingTriangles: [4294967296],
    ));
    final offThread = await decodeSightlineModelOffThread(gzip);
    expect(offThread, await decodeSightlineModel(gzip));
    final ground = offThread['ground'] as Map<String, dynamic>;
    expect(ground['vertices'], isNot(isA<Float64List>()));
    expect(ground['triangles'], [0, 1, 2.5]);
    expect(ground['standingTriangles'], [4294967296]);
  });

  test('a model with no ground decodes', () async {
    final gzip = _gzip({'version': 1, 'walls': []});
    expect(await decodeSightlineModelOffThread(gzip), {
      'version': 1,
      'walls': [],
    });
  });

  test('a model holding the text that marks negative zero still decodes',
      () async {
    final gzip = _gzip({
      ..._model(),
      'note': 'JSON.stringify writes -0 as 0',
    });
    expect(
      await decodeSightlineModelOffThread(gzip),
      await decodeSightlineModel(gzip),
    );
  });

  test('a damaged file fails as it does on the UI thread', () async {
    final gzip = _gzip(_model());
    gzip[gzip.length ~/ 2] ^= 0xff;
    await expectLater(
      decodeSightlineModelOffThread(gzip),
      throwsFormatException,
    );
    await expectLater(
      decodeSightlineModelOffThread(_gzip([1, 2, 3])),
      throwsFormatException,
    );
  });
}
