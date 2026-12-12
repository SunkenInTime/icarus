import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;

const _alreadyCompressed = {
  '.png',
  '.jpg',
  '.jpeg',
  '.webp',
  '.gif',
  '.ica',
  '.zip',
};

typedef NamedBytes = ({String name, Uint8List bytes});

Future<void> zipExportDirectory(String outPath, String directoryPath) =>
    compute(
      _zipDirectory,
      (outPath: outPath, directoryPath: directoryPath),
      debugLabel: 'export zip',
    );

Future<void> zipStrategyExport(
  String outPath, {
  required String imagesPath,
  required NamedBytes json,
}) =>
    compute(
      _zipStrategy,
      (outPath: outPath, imagesPath: imagesPath, json: json),
      debugLabel: 'export zip',
    );

Future<void> _zipDirectory(
  ({String outPath, String directoryPath}) zip,
) async {
  final encoder = ZipFileEncoder()..create(zip.outPath);
  final root = Directory(zip.directoryPath);
  for (final entity in root.listSync(recursive: true)) {
    final name = path.posix
        .fromUri(path.toUri(path.relative(entity.path, from: root.path)));
    switch (entity) {
      case Directory():
        final stat = entity.statSync();
        encoder.addArchiveFile(ArchiveFile.directory(name)
          ..mode = stat.mode
          ..lastModTime = stat.modified.millisecondsSinceEpoch ~/ 1000);
      case File():
        await _addFile(encoder, entity, name);
    }
  }
  await encoder.close();
}

Future<void> _zipStrategy(
  ({String outPath, String imagesPath, NamedBytes json}) zip,
) async {
  final encoder = ZipFileEncoder()..create(zip.outPath);
  await for (final entity in Directory(zip.imagesPath).list()) {
    if (entity is File) {
      await _addFile(encoder, entity, path.basename(entity.path));
    }
  }
  encoder.addArchiveFile(ArchiveFile.bytes(zip.json.name, zip.json.bytes));
  await encoder.close();
}

Future<void> _addFile(ZipFileEncoder encoder, File file, String name) async {
  if (!_alreadyCompressed.contains(path.extension(file.path).toLowerCase())) {
    return encoder.addFile(file, name);
  }
  final stream = InputFileStream(file.path);
  final stat = await file.stat();
  encoder.addArchiveFile(ArchiveFile.stream(name, stream)
    ..compression = CompressionType.none
    ..mode = stat.mode
    ..lastModTime = stat.modified.millisecondsSinceEpoch ~/ 1000);
  await stream.close();
}
