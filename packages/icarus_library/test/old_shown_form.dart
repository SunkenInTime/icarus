import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/src/cloud/codec.dart';

String _targetKey(Target target) => switch (target) {
  StrategyTarget() => 'strategy',
  PageTarget(:final pagePublicId) => 'page:$pagePublicId',
  SettingsTarget(:final pagePublicId) => 'settings:$pagePublicId',
  ElementTarget(:final elementPublicId) => 'element:$elementPublicId',
  LineupTarget(:final lineupPublicId) => 'lineup:$lineupPublicId',
};

List<Object?> _shownRow(String key, ShownRow row) => [
  key,
  row.page,
  row.revision,
  row.digest,
];

Map<String, int> _livesOf(Map<String, ShownRow> rows) => {
  for (final MapEntry(:key, :value) in rows.entries) key: ?value.life,
};

Map<String, Object?>? _unlessEmpty(Map<String, Object?> lives) =>
    lives.values.every((value) => value is Map && value.isEmpty) ||
        lives.isEmpty
    ? null
    : lives;

typedef _PageRows = List<(Target, ShownRow)>;

Map<String, _PageRows> _rowsByPage(Shown shown) {
  final byPage = <String, _PageRows>{};
  for (final MapEntry(:key, :value) in shown.rows.entries) {
    (byPage[value.page] ??= []).add((key, value));
  }
  return byPage;
}

Set<String> _groupPages(Shown shown, Map<String, _PageRows> byPage) => {
  ...shown.content.keys,
  ...byPage.keys,
  for (final MapEntry(:key, :value) in shown.pageReads.entries)
    if (isDebt(value)) key,
};

Map<ShownPiece, Map<String, Object?>> oldFormGroups(Shown shown) {
  final now = shownToGroups(shown);
  final byPage = _rowsByPage(shown);
  return {
    const ListPiece(): _headerGroup(shown, now[const ListPiece()]!['read']),
    for (final page in _groupPages(shown, byPage))
      PagePiece(page): _pageGroup(
        shown,
        page,
        byPage[page] ?? const [],
        now[PagePiece(page)]?['read'],
      ),
  };
}

Map<String, Object?> _headerGroup(Shown shown, Object? read) => {
  'version': 1,
  'strategy': [
    if (shown.strategy case final strategy?) _shownRow('strategy', strategy),
  ],
  'pages': [
    for (final MapEntry(:key, :value) in shown.pages.entries)
      _shownRow(key, value),
  ],
  'settings': [
    for (final MapEntry(:key, :value) in shown.settings.entries)
      _shownRow(key, value),
  ],
  'highest': [
    for (final MapEntry(:key, :value) in shown.highest.entries)
      [_targetKey(key), value.revisionOnTheWire],
  ],
  'lives': ?_unlessEmpty({
    'strategy': _livesOf({'strategy': ?shown.strategy}),
    'pages': _livesOf(shown.pages),
    'settings': _livesOf(shown.settings),
    'highest': {
      for (final MapEntry(:key, :value) in shown.highest.entries)
        _targetKey(key): ?value.lifeOnTheWire,
    },
  }),
  'read': ?read,
};

Map<String, Object?> _pageGroup(
  Shown shown,
  String page,
  _PageRows rows,
  Object? read,
) => {
  'version': 1,
  'page': page,
  'content': switch (shown.content[page]) {
    null => null,
    final content => [
      for (final MapEntry(:key, :value) in content.entries) ['$key', value],
    ],
  },
  'rows': [for (final (key, value) in rows) _shownRow(_targetKey(key), value)],
  'lives': ?_unlessEmpty({
    for (final (key, value) in rows) _targetKey(key): ?value.life,
  }),
  'read': ?read,
};
