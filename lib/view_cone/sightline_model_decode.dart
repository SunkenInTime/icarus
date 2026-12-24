import 'dart:convert';
import 'dart:typed_data';

import 'sightline_model_decode_web.dart'
    if (dart.library.io) 'sightline_model_decode_io.dart' as platform;
import 'vision_world_gzip.dart';

Future<Map<String, dynamic>> decodeSightlineModelOffThread(Uint8List gzip) =>
    platform.decodeModelOffThread(gzip, meshKey: 'ground');

/// The movement mesh, whose bulk is the detailed floor.
Future<Map<String, dynamic>> decodeNavigationOffThread(Uint8List gzip) =>
    platform.decodeModelOffThread(gzip, meshKey: 'floorMesh');

Future<Map<String, dynamic>> decodeSightlineModel(Uint8List gzip) async =>
    sightlineModelFromJson(utf8.decode(await inflateWorldGzip(gzip)));

Map<String, dynamic> sightlineModelFromJson(String json) {
  final decoded = jsonDecode(json);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('SVG sightline asset must be an object.');
  }
  return decoded;
}
