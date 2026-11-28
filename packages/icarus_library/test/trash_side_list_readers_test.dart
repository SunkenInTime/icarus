import 'dart:io';

import 'package:test/test.dart';

const keepers = {'lib/src/cloud/shown.dart', 'lib/src/cloud/codec.dart'};

const readersIn = 'lib/src/cloud/visible.dart';

const readers = ['restoringFrom', 'trashOffered'];

Iterable<File> dartFilesUnder(String root) => Directory(root).existsSync()
    ? Directory(root)
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'))
    : const [];

String functionNamed(String source, String name) {
  final start = source.indexOf(RegExp('^\\S.* $name\\(', multiLine: true));
  expect(start, isNot(-1), reason: '$readersIn has no $name');
  final end = source.indexOf('\n\n', start);
  return source.substring(start, end == -1 ? source.length : end);
}

void main() {
  test('the page list\'s trash is read only by a restore\'s application and '
      'the trash offered for restore', () {
    final elsewhere = <String>[];
    for (final file in [
      ...dartFilesUnder('lib'),
      ...dartFilesUnder('../../lib'),
    ]) {
      final path = file.path.replaceAll('\\', '/');
      if (keepers.contains(path) || path == readersIn) continue;
      if (file.readAsStringSync().contains('trashListed')) elsewhere.add(path);
    }
    expect(elsewhere, isEmpty);
    final source = File(readersIn).readAsStringSync().replaceAll('\r\n', '\n');
    final inReaders = [
      for (final name in readers)
        'trashListed'.allMatches(functionNamed(source, name)).length,
    ];
    expect(inReaders, everyElement(greaterThan(0)));
    expect(
      'trashListed'.allMatches(source).length,
      inReaders.reduce((a, b) => a + b),
    );
  });
}
