part of 'store.dart';

extension _SearchStore on LibraryStore {
  Future<StrategySearch> _findStrategies() async {
    if (_settle() case StorageFailed(:final failure)) {
      return StrategiesNotSearched(failure);
    }
    final List<String> areas;
    switch (await _lease.areas(strategyAreaPrefix)) {
      case StorageFailed(:final failure):
        return StrategiesNotSearched(failure);
      case Done(:final value):
        areas = value;
    }
    final listed = <String>{};
    final rebuilt = <String, StrategySummary>{};
    final unreadable = <String, LoadedStrategy>{};
    final refused = <String>[];
    for (final area in areas) {
      final digest = switch (strategyAreaNamed(area)) {
        StrategyArea(:final digest) => digest,
        null => null,
      };
      if (digest == null) continue;
      listed.add(digest);
      if (_summaries.containsKey(digest) || _unreadable.containsKey(digest)) {
        continue;
      }
      switch (await _rebuilt(digest)) {
        case _RebuiltSummary(:final summary):
          rebuilt[digest] = summary;
        case _RebuildNotRead(:final failure):
          return StrategiesNotSearched(failure);
        case _HeaderUnreadable() || _HeaderMissing():
          if (_strategies[digest] case final strategy?) {
            unreadable[digest] = strategy;
          }
        case _RebuildRefused(:final refusal, :final header):
          _listRefused(digest, header, refusal);
          refused.add(digest);
        case _NoStrategyThere():
          break;
      }
    }
    final gone = [
      for (final digest in {..._summaries.keys, ..._refusedThisSession.keys})
        if (!listed.contains(digest)) digest,
    ];
    for (final MapEntry(key: digest, value: summary) in rebuilt.entries) {
      _keepInMemory(digest, summary);
    }
    for (final strategy in unreadable.values) {
      _listUnreadable(strategy.digest, strategy.header);
    }
    gone.forEach(_listGone);
    return StrategiesFound(
      rebuilt: rebuilt.values.toList(),
      unreadable: [
        for (final digest in [...unreadable.keys, ...refused, ...gone])
          _unreadable[digest]!,
      ],
    );
  }
}
