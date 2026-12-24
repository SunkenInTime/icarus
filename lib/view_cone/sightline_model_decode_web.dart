import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'sightline_model_decode.dart';
import 'vision_world_gzip.dart';

const _workerSource = r'''
const meshArrays = [
  ['vertices', Float64Array, (v) => typeof v === 'number'],
  ['triangles', Int32Array, (v) => Number.isInteger(v) && (v | 0) === v],
  ['standingTriangles', Int32Array, (v) => Number.isInteger(v) && (v | 0) === v],
];
async function decode({ gzip, meshKey }) {
  const inflated = await new Response(
    new Response(gzip).body.pipeThrough(new DecompressionStream('gzip')),
  ).arrayBuffer();
  const footer = new DataView(gzip.buffer, gzip.byteOffset + gzip.byteLength - 4);
  if (footer.getUint32(0, true) !== inflated.byteLength) throw new Error('length');
  const json = new TextDecoder('utf-8', { fatal: true }).decode(inflated);
  const mesh = JSON.parse(json)[meshKey];
  const meshAt = json.search(new RegExp(`"${meshKey}"\\s*:\\s*\\{`));
  const cuts = [];
  for (const [key, TypedArray, fits] of meshArrays) {
    const values = mesh?.[key];
    if (!Array.isArray(values) || values.length === 0 || !values.every(fits)) continue;
    const opening = new RegExp(`"${key}"\\s*:\\s*\\[`, 'g');
    opening.lastIndex = meshAt;
    if (meshAt < 0 || !opening.test(json)) continue;
    const from = opening.lastIndex;
    cuts.push({ key, from, to: json.indexOf(']', from), typed: new TypedArray(values) });
  }
  cuts.sort((a, b) => a.from - b.from);
  let rest = '';
  let kept = 0;
  for (const { from, to } of cuts) {
    rest += json.slice(kept, from);
    kept = to;
  }
  rest += json.slice(kept);
  // Proves each cut emptied the mesh's own array, not another of its name.
  const restMesh = JSON.parse(rest)[meshKey];
  if (cuts.some(({ key }) => restMesh[key].length !== 0)) throw new Error('cut');
  return { rest, ...Object.fromEntries(cuts.map(({ key, typed }) => [key, typed])) };
}
self.onmessage = (event) => decode(event.data).then(
  (reply) => self.postMessage(
    reply,
    ['vertices', 'triangles', 'standingTriangles'].flatMap((key) => reply[key] ? [reply[key].buffer] : []),
  ),
  () => self.postMessage(null),
);
''';

@JS('Blob')
extension type _Blob._(JSObject _) implements JSObject {
  external factory _Blob(JSArray<JSAny> parts, _BlobOptions options);
}

extension type _BlobOptions._(JSObject _) implements JSObject {
  external factory _BlobOptions({String type});
}

@JS('URL')
extension type _Url._(JSObject _) implements JSObject {
  external static String createObjectURL(_Blob blob);
  external static void revokeObjectURL(String url);
}

@JS('Worker')
extension type _Worker._(JSObject _) implements JSObject {
  external factory _Worker(String url);
  external set onmessage(JSFunction handler);
  external set onerror(JSFunction handler);
  external set onmessageerror(JSFunction handler);
  external void postMessage(JSAny message);
  external void terminate();
}

extension type _Request._(JSObject _) implements JSObject {
  external factory _Request({JSUint8Array gzip, String meshKey});
}

extension type _MessageEvent._(JSObject _) implements JSObject {
  external _Reply? get data;
}

extension type _Reply._(JSObject _) implements JSObject {
  external String get rest;
  external JSFloat64Array? get vertices;
  external JSInt32Array? get triangles;
  external JSInt32Array? get standingTriangles;
}

Future<Map<String, dynamic>> decodeModelOffThread(Uint8List gzip,
    {required String meshKey}) async {
  if (const bool.fromEnvironment('dart.tool.dart2wasm') ||
      !globalContext.has('Worker') ||
      !globalContext.has('DecompressionStream')) {
    return decodeSightlineModel(gzip);
  }
  checkWorldGzipHeader(gzip);
  final reply = await _decodeInWorker(gzip, meshKey);
  if (reply == null) return decodeSightlineModel(gzip);
  final model = sightlineModelFromJson(reply.rest);
  final typed = <String, List<num>?>{
    'vertices': reply.vertices?.toDart,
    'triangles': reply.triangles?.toDart,
    'standingTriangles': reply.standingTriangles?.toDart,
  };
  final mesh = model[meshKey];
  for (final MapEntry(:key, :value) in typed.entries) {
    if (value != null) (mesh as Map<String, dynamic>)[key] = value;
  }
  return model;
}

Future<_Reply?> _decodeInWorker(Uint8List gzip, String meshKey) async {
  final url = _Url.createObjectURL(
    _Blob([_workerSource.toJS].toJS, _BlobOptions(type: 'text/javascript')),
  );
  _Worker? worker;
  try {
    final reply = Completer<_Reply?>();
    final failed = ((JSAny _) {
      if (!reply.isCompleted) reply.complete(null);
    }).toJS;
    worker = _Worker(url)
      ..onmessage = ((_MessageEvent event) => reply.complete(event.data)).toJS
      ..onerror = failed
      ..onmessageerror = failed;
    worker.postMessage(_Request(gzip: gzip.toJS, meshKey: meshKey));
    return await reply.future;
  } on Object {
    return null;
  } finally {
    worker?.terminate();
    _Url.revokeObjectURL(url);
  }
}
