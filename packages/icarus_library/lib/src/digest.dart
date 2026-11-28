import 'dart:typed_data';

import 'package:crypto/crypto.dart';

const digestLength = 32;

String digestOf(String text) {
  final bytes = ByteData(text.length * 2);
  for (var i = 0; i < text.length; i++) {
    bytes.setUint16(i * 2, text.codeUnitAt(i), Endian.little);
  }
  return sha256
      .convert(bytes.buffer.asUint8List())
      .toString()
      .substring(0, digestLength);
}
