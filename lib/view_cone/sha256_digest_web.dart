import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:cryptography_plus/cryptography_plus.dart';

extension type _SubtleCrypto._(JSObject _) implements JSObject {
  external JSPromise<JSArrayBuffer> digest(String algorithm, JSUint8Array data);
}

extension type _Crypto._(JSObject _) implements JSObject {
  external _SubtleCrypto? get subtle;
}

/// Computes lowercase hex SHA-256 using native WebCrypto (`crypto.subtle`) when
/// available in a secure context, falling back to `cryptography_plus` otherwise
/// (e.g. non-HTTPS local LAN URLs).
Future<String> sha256Hex(List<int> bytes) async {
  final cryptoObj = globalContext['crypto'];
  if (cryptoObj != null && cryptoObj.isA<JSObject>()) {
    final subtle = (cryptoObj as _Crypto).subtle;
    if (subtle != null) {
      final input =
          bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
      final digest = (await subtle.digest('SHA-256', input.toJS).toDart)
          .toDart
          .asUint8List();
      final buffer = StringBuffer();
      for (final b in digest) {
        buffer.write(b.toRadixString(16).padLeft(2, '0'));
      }
      return buffer.toString();
    }
  }
  final hash = await Sha256().hash(bytes);
  return hash.bytes
      .map((value) => value.toRadixString(16).padLeft(2, '0'))
      .join();
}
