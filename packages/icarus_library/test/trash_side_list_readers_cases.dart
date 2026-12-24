import 'dart:io';

import 'package:test/test.dart';

final names = RegExp(
  r'\btrashListed\b|\bTrashListed\b|\bTrashKnown\b|\bTrashNotKnown\b|'
  r'\bTrashUnreadable\b|\brestoringFrom\b|\btrashOffered\b|'
  r'\btrashedPages\b|\.trash\b|\btrash:',
);

const allowed = {
  'packages/icarus_library/lib/src/cloud/events.dart': {
    'TrashListed',
    'TrashNotKnown',
    'TrashKnown',
    'TrashUnreadable',
    'HeaderRead',
  },
  'packages/icarus_library/lib/src/cloud/shown.dart': {
    'Shown.Shown',
    'Shown.trashListed',
    'Shown.fencedAt',
    'Shown._with',
    'Shown._withList',
    'Shown.withTrashFrom',
    'Shown.inNewSession',
    'Shown.==',
  },
  'packages/icarus_library/lib/src/cloud/codec.dart': {
    '_sameHeader',
    '_headerGroup',
    'shownFromGroups',
    '_trashFrom',
  },
  'packages/icarus_library/lib/src/cloud/queue.dart': {'_tookTrash'},
  'packages/icarus_library/lib/src/cloud/visible.dart': {
    'restoringFrom',
    'trashOffered',
    'visibleOver',
  },
  'packages/icarus_library/lib/src/store/cloud_store.dart': {
    '_CloudStore._commitCloud',
    '_trashOutOfPlace',
    '_trashInPlace',
    '_CloudStore._queueOf',
  },
  'packages/icarus_library/lib/icarus_library.dart': {'export'},
  'lib/collab/cloud_results.dart': {'RemotePageList', 'pageListRead', '_trash'},
  'lib/collab/convex_strategy_repository.dart': {
    'ConvexStrategyRepository._pageList',
  },
  'lib/dev/drive/cloud_store/store_mutations.dart': {'storeRestorePage'},
  'lib/strategy/store_page_structure.dart': {
    'StorePageStructure.offeredIn',
    'StorePageStructure._trashReadSinceItLeft',
  },
};

final _classLike = RegExp(r'\b(?:class|enum|extension|mixin)\s+(\w+)');

final _skipped = RegExp(
  r'^(?:}|\)|//|@|import |part |return\b|if\b|for\b|case\b|switch\b|\.\.)',
);

String afterRecordType(String text) {
  if (!text.startsWith('(')) return text;
  var depth = 0;
  for (final (at, char) in text.split('').indexed) {
    if (char == '(') depth++;
    if (char == ')' && --depth == 0) return text.substring(at + 1).trimLeft();
  }
  return text;
}

String? declared(String line) {
  final text = afterRecordType(line.trim());
  if (text.startsWith('export ')) return 'export';
  if (_skipped.hasMatch(text)) return null;
  if (_classLike.firstMatch(text) case final match?) return match.group(1);
  if (text.contains('operator ==')) return '==';
  final cut = [
    for (final mark in ['(', ' =', ';', ' {'])
      if (text.indexOf(mark) case final at when at >= 0) at,
  ].fold(text.length, (a, b) => a < b ? a : b);
  final head = text.substring(0, cut).replaceAll(RegExp(r'<[^>]*>'), '');
  return RegExp(r'(\w+)\s*$').firstMatch(head)?.group(1);
}

String enclosing(List<String> lines, int at) {
  var top = at;
  while (top > 0 &&
      (lines[top].isEmpty ||
          lines[top].startsWith(' ') ||
          lines[top].startsWith('}') ||
          lines[top].startsWith(')'))) {
    top--;
  }
  final topName = declared(lines[top]) ?? '?';
  if (!_classLike.hasMatch(lines[top])) return topName;
  for (var index = at; index > top; index--) {
    final line = lines[index];
    if (line.startsWith('  ') && !line.startsWith('   ')) {
      if (declared(line) case final member?) return '$topName.$member';
    }
  }
  return topName;
}

Iterable<File> dartFilesUnder(String root) => Directory(root).existsSync()
    ? Directory(root)
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'))
          .where((file) => !file.path.contains('/generated/'))
    : const [];

void main() {
  test('the page list\'s trash is named only where it is stored, loaded, '
      'checked as a reply is taken, and replaced, by a restore\'s draw '
      '(restoringFrom) and its two callers, and by the trash offered for '
      'restore. It reads source text: it does not see the list reached '
      'under another name (a getter or a copy), or what a caller of '
      'restoringFrom or trashOffered does with what they return', () {
    final root = Directory.current.path.endsWith('icarus_library')
        ? '../..'
        : '.';
    final found = <String>{};
    for (final file in [
      ...dartFilesUnder('$root/packages/icarus_library/lib'),
      ...dartFilesUnder('$root/lib'),
    ]) {
      final path = file.path
          .replaceAll('\\', '/')
          .replaceFirst(RegExp(r'^(\.\./\.\./|\./)'), '');
      final lines = file
          .readAsStringSync()
          .replaceAll('\r\n', '\n')
          .split('\n');
      for (final (index, line) in lines.indexed) {
        if (line.trimLeft().startsWith('//')) continue;
        if (!names.hasMatch(line)) continue;
        final where = enclosing(lines, index);
        final inFile = allowed[path] ?? const <String>{};
        if (!inFile.contains(where) &&
            !inFile.contains(where.split('.').first)) {
          found.add('$path $where: ${line.trim()}');
        }
      }
    }
    expect(found, isEmpty);
  });
}
