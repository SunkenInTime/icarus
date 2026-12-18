import 'dart:collection';

import 'package:collection/collection.dart';

import '../json.dart';
import '../outcome.dart';
import '../payloads.dart';
import '../rows.dart';
import '../strategy_rows.dart';
import '../wire.dart';
import '../cloud/account.dart';
import '../cloud/codec.dart';
import '../cloud/queue.dart';
import '../cloud/sync.dart';

const summaryVersion = 6;

enum Sides { attack, defend, mixed }

sealed class SummarySync {
  const SummarySync();
}

final class KeptHere extends SummarySync {
  const KeptHere();
}

final class KeptInCloud extends SummarySync {
  const KeptInCloud(this.owner, this.tally);

  final CloudOwner owner;
  final Tally tally;
}

final class CloudUnverified extends SummarySync {
  const CloudUnverified(this.owner);

  final CloudOwner owner;
}

sealed class Readability {
  const Readability();
}

final class AllReadable extends Readability {
  const AllReadable();
}

final class SomeUnreadable extends Readability {
  const SomeUnreadable({required this.damaged, required this.newer});

  final int damaged;
  final int newer;
}

int _byPlaceThenId((int, String) a, (int, String) b) =>
    a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2);

List<String> _agentsInReadingOrder(
  Iterable<ElementRow> elements,
  Iterable<LineupGroupRow> lineupGroups,
) {
  final placed = [
    for (final row in elements)
      if (row case LiveElement(
        :final payload,
        :final sortIndex,
        :final publicId,
      ) when payload.kind == ElementKind.agent)
        if (payload.data.raw['type'] case final String type)
          (place: (sortIndex, publicId), type: type),
  ]..sort((a, b) => _byPlaceThenId(a.place, b.place));
  final groups = [
    for (final row in lineupGroups)
      if (row case LiveLineupGroup(
        :final payload,
        :final sortIndex,
        :final publicId,
      ))
        (place: (sortIndex, publicId), origins: payload.data.raw['origins']),
  ]..sort((a, b) => _byPlaceThenId(a.place, b.place));
  return {
    for (final agent in placed) agent.type,
    for (final group in groups)
      if (group.origins case final List<Object?> origins)
        for (final origin in origins)
          if (origin case {'agent': {'type': final String type}}) type,
  }.toList();
}

final class PageTally {
  PageTally({
    required this.items,
    required Map<String, int> agents,
    required this.damaged,
    required this.newer,
    List<String> order = const [],
  }) : agents = Map.unmodifiable(agents),
       order = List.unmodifiable(order);

  factory PageTally.count({
    required Iterable<ElementRow> elements,
    required Iterable<LineupGroupRow> lineupGroups,
    int damaged = 0,
    int newer = 0,
  }) {
    var tally = empty.plusDamaged(damaged).plusNewer(newer);
    for (final row in elements) {
      tally = tally._plus(row);
    }
    for (final row in lineupGroups) {
      if (row is UnreadableLineupGroup) tally = tally.plusDamaged(1);
    }
    return tally._with(order: _agentsInReadingOrder(elements, lineupGroups));
  }

  static final empty = PageTally(
    items: 0,
    agents: const {},
    damaged: 0,
    newer: 0,
  );

  final int items;
  final Map<String, int> agents;
  final int damaged;
  final int newer;
  final List<String> order;

  PageTally _with({
    int? items,
    Map<String, int>? agents,
    int damaged = 0,
    int newer = 0,
    List<String>? order,
  }) => PageTally(
    items: items ?? this.items,
    agents: agents ?? this.agents,
    damaged: this.damaged + damaged,
    newer: this.newer + newer,
    order: order ?? this.order,
  );

  PageTally plusDamaged(int count) => _with(damaged: count);

  PageTally plusNewer(int count) => _with(newer: count);

  PageTally _plus(ElementRow row) {
    final (:damaged, :newer, :live, :agent) = _countOf(row);
    if (!live) return _with(damaged: damaged, newer: newer);
    return _with(
      damaged: damaged,
      newer: newer,
      items: items + 1,
      agents: agent == null
          ? agents
          : {...agents, agent: (agents[agent] ?? 0) + 1},
    );
  }

  Map<String, Object?> toJson() => {
    'items': items,
    'agents': {for (final key in agents.keys.sorted()) key: agents[key]},
    'damaged': damaged,
    'newer': newer,
    'order': order,
  };

  static Decoded<PageTally> decode(Object? json) =>
      JsonFields.read(json, 'page tally', (fields) {
        final items = fields.whole('items');
        final damaged = fields.whole('damaged');
        final newer = fields.whole('newer');
        final agents = fields.object('agents').raw;
        if (!agents.values.every(isSafeWhole)) {
          fields.reject('expected agent counts');
        }
        final order = fields.json['order'];
        if (order is! List<Object?> || order.any((type) => type is! String)) {
          fields.reject('expected the agents in order');
        }
        return () => PageTally(
          items: items,
          agents: {
            for (final MapEntry(:key, :value) in agents.entries)
              key: (value as num).toInt(),
          },
          damaged: damaged,
          newer: newer,
          order: (order! as List<Object?>).cast<String>(),
        );
      });

  @override
  bool operator ==(Object other) =>
      other is PageTally && sameJson(toJson(), other.toJson());

  @override
  int get hashCode => canonicalJson(toJson()).hashCode;
}

typedef _RowCount = ({int damaged, int newer, bool live, String? agent});

_RowCount _countOf(ElementRow row) => (
  damaged: row is UnreadableElement && row.reason is Damaged ? 1 : 0,
  newer: row is UnreadableElement && row.reason is FromNewerBuild ? 1 : 0,
  live: switch (row) {
    LiveElement() => true,
    DeletedElement() => false,
    UnreadableElement(:final deleted) => deleted == false,
  },
  agent: switch (row) {
    LiveElement(:final payload) when payload.kind == ElementKind.agent =>
      switch (payload.data.raw['type']) {
        final String type => type,
        _ => null,
      },
    _ => null,
  },
);

typedef _Place = (int, String);

typedef _OriginPlace = (int, String, int);

int _byOriginPlace(_OriginPlace a, _OriginPlace b) {
  final byPlace = _byPlaceThenId((a.$1, a.$2), (b.$1, b.$2));
  return byPlace != 0 ? byPlace : a.$3.compareTo(b.$3);
}

final class _Counted {
  const _Counted(this.count, this.agent);

  final _RowCount count;
  final (_Place, String)? agent;
}

final class _GroupCounted {
  const _GroupCounted(this.damaged, this.origins);

  final int damaged;
  final List<(_OriginPlace, String)> origins;
}

final class PageTallyIndex {
  PageTallyIndex(
    Iterable<ElementRow> elements,
    Iterable<LineupGroupRow> lineupGroups,
  ) {
    for (final row in elements) {
      setElement(row.key, row);
    }
    for (final row in lineupGroups) {
      setLineupGroup(row.key, row);
    }
  }

  final _elements = <RowKey, _Counted>{};
  final _groups = <RowKey, _GroupCounted>{};
  int _items = 0;
  int _damaged = 0;
  int _newer = 0;
  final _agents = <String, int>{};
  final _agentPlaces = <String, SplayTreeSet<_Place>>{};
  final _originPlaces = <String, SplayTreeSet<_OriginPlace>>{};

  Iterable<RowKey> get keys => [..._elements.keys, ..._groups.keys];

  void setElement(RowKey key, ElementRow? row) {
    if (_elements.remove(key) case final was?) _count(was, -1);
    if (row == null) return;
    final counted = _Counted(_countOf(row), switch (row) {
      LiveElement(:final payload, :final sortIndex, :final publicId)
          when payload.kind == ElementKind.agent =>
        switch (payload.data.raw['type']) {
          final String type => ((sortIndex, publicId), type),
          _ => null,
        },
      _ => null,
    });
    _elements[key] = counted;
    _count(counted, 1);
  }

  void setLineupGroup(RowKey key, LineupGroupRow? row) {
    if (_groups.remove(key) case final was?) _countGroup(was, -1);
    if (row == null) return;
    final counted = _GroupCounted(row is UnreadableLineupGroup ? 1 : 0, [
      if (row case LiveLineupGroup(
        :final payload,
        :final sortIndex,
        :final publicId,
      ))
        if (payload.data.raw['origins'] case final List<Object?> origins)
          for (final (index, origin) in origins.indexed)
            if (origin case {'agent': {'type': final String type}})
              ((sortIndex, publicId, index), type),
    ]);
    _groups[key] = counted;
    _countGroup(counted, 1);
  }

  void _count(_Counted counted, int by) {
    final (:damaged, :newer, :live, :agent) = counted.count;
    _damaged += by * damaged;
    _newer += by * newer;
    if (live) {
      _items += by;
      if (agent != null) {
        final now = (_agents[agent] ?? 0) + by;
        now == 0 ? _agents.remove(agent) : _agents[agent] = now;
      }
    }
    if (counted.agent case (final place, final type)) {
      final places = _agentPlaces[type] ??= SplayTreeSet(_byPlaceThenId);
      by > 0 ? places.add(place) : places.remove(place);
      if (places.isEmpty) _agentPlaces.remove(type);
    }
  }

  void _countGroup(_GroupCounted counted, int by) {
    _damaged += by * counted.damaged;
    for (final (place, type) in counted.origins) {
      final places = _originPlaces[type] ??= SplayTreeSet(_byOriginPlace);
      by > 0 ? places.add(place) : places.remove(place);
      if (places.isEmpty) _originPlaces.remove(type);
    }
  }

  PageTally tally({required int damaged, required int newer}) {
    final agentTypes = [..._agentPlaces.keys]
      ..sort(
        (a, b) =>
            _byPlaceThenId(_agentPlaces[a]!.first, _agentPlaces[b]!.first),
      );
    final originTypes =
        [
          for (final type in _originPlaces.keys)
            if (!_agentPlaces.containsKey(type)) type,
        ]..sort(
          (a, b) =>
              _byOriginPlace(_originPlaces[a]!.first, _originPlaces[b]!.first),
        );
    return PageTally(
      items: _items,
      agents: _agents,
      damaged: _damaged + damaged,
      newer: _newer + newer,
      order: [...agentTypes, ...originTypes],
    );
  }
}

final class StrategySummary {
  StrategySummary._({
    required this.publicId,
    required this.name,
    required this.mapData,
    required this.folderPublicId,
    required this.createdAt,
    required this.updatedAt,
    required this.pageCount,
    required this.sides,
    required this.firstPageIsAttack,
    required List<String> agents,
    required List<String> agentsInOrder,
    required this.itemCount,
    required this.readability,
    required this.elsewhere,
    required Map<String, PageTally> tallies,
    required this.sync,
  }) : agents = List.unmodifiable(agents),
       agentsInOrder = List.unmodifiable(agentsInOrder),
       tallies = Map.unmodifiable(tallies);

  factory StrategySummary.of({
    required ReadableStrategy strategy,
    required Iterable<PageRow> pages,
    required Iterable<PageSettingsRow> settings,
    required Map<String, PageTally> tallies,
    required PageTally elsewhere,
    SummarySync sync = const KeptHere(),
  }) {
    final pageIds = {for (final page in pages) page.publicId};
    tallies = {
      for (final MapEntry(:key, :value) in tallies.entries)
        if (pageIds.contains(key) && value != PageTally.empty) key: value,
    };
    final damaged =
        tallies.values.fold(0, (sum, tally) => sum + tally.damaged) +
        pages.whereType<UnreadablePage>().length +
        settings.whereType<UnreadablePageSettings>().length +
        elsewhere.damaged;
    final newer =
        tallies.values.fold(0, (sum, tally) => sum + tally.newer) +
        elsewhere.newer;
    final live = pages.whereType<LivePage>().toList();
    final liveTallies = [
      for (final page in live) tallies[page.publicId] ?? PageTally.empty,
    ];
    final attack = live.where((page) => page.isAttack).length;
    final inOrder = [...live]
      ..sort(
        (a, b) => a.sortIndex != b.sortIndex
            ? a.sortIndex.compareTo(b.sortIndex)
            : a.publicId.compareTo(b.publicId),
      );
    return StrategySummary._(
      publicId: strategy.publicId,
      name: strategy.name,
      mapData: strategy.mapData,
      folderPublicId: strategy.folderPublicId,
      createdAt: strategy.createdAt,
      updatedAt: strategy.updatedAt,
      pageCount: live.length,
      sides: switch (attack) {
        0 => Sides.defend,
        _ when attack == live.length => Sides.attack,
        _ => Sides.mixed,
      },
      firstPageIsAttack: inOrder.firstOrNull?.isAttack,
      agents: {for (final tally in liveTallies) ...tally.agents.keys}.sorted(),
      agentsInOrder: {
        for (final page in inOrder) ...?tallies[page.publicId]?.order,
      }.toList(),
      itemCount: liveTallies.fold(0, (sum, tally) => sum + tally.items),
      readability: damaged == 0 && newer == 0
          ? const AllReadable()
          : SomeUnreadable(damaged: damaged, newer: newer),
      elsewhere: elsewhere,
      tallies: tallies,
      sync: sync,
    );
  }

  final String publicId;
  final String name;
  final String mapData;
  final String? folderPublicId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int pageCount;
  final Sides sides;
  final bool? firstPageIsAttack;
  final List<String> agents;
  final List<String> agentsInOrder;
  final int itemCount;
  final Readability readability;
  final PageTally elsewhere;
  final Map<String, PageTally> tallies;
  final SummarySync sync;

  StrategySummary withSync(SummarySync sync) => StrategySummary._(
    publicId: publicId,
    name: name,
    mapData: mapData,
    folderPublicId: folderPublicId,
    createdAt: createdAt,
    updatedAt: updatedAt,
    pageCount: pageCount,
    sides: sides,
    firstPageIsAttack: firstPageIsAttack,
    agents: agents,
    agentsInOrder: agentsInOrder,
    itemCount: itemCount,
    readability: readability,
    elsewhere: elsewhere,
    tallies: tallies,
    sync: sync,
  );

  static Set<String> pagesCounted(Iterable<RowWrite> writes) => {
    for (final write in writes) ...[
      if (write case RowChanged(before: ElementRow(:final pagePublicId)))
        pagePublicId,
      if (write case RowChanged(before: LineupGroupRow(:final pagePublicId)))
        pagePublicId,
      if (write.after case ElementRow(:final pagePublicId)) pagePublicId,
      if (write.after case LineupGroupRow(:final pagePublicId)) pagePublicId,
    ],
  };

  StrategySummary after(
    ReadableStrategy strategy,
    Iterable<PageRow> pages,
    Iterable<PageSettingsRow> settings,
    Map<String, PageTally> recounted,
  ) => StrategySummary.of(
    strategy: strategy,
    pages: pages,
    settings: settings,
    tallies: {...tallies, ...recounted},
    elsewhere: elsewhere,
    sync: sync,
  );

  StrategySummary afterPages(
    StrategyRowSet written, {
    required Set<String> content,
    required Iterable<PageRow> pages,
    required Iterable<PageSettingsRow> settings,
  }) => after(written.strategy, pages, settings, {
    for (final page in content)
      page: PageTally.count(
        elements: written.elementsOn(page),
        lineupGroups: written.lineupGroupsOn(page),
      ),
  });

  StrategySummary filed({
    required String name,
    required String? folderPublicId,
  }) => StrategySummary._(
    publicId: publicId,
    name: name,
    mapData: mapData,
    folderPublicId: folderPublicId,
    createdAt: createdAt,
    updatedAt: updatedAt,
    pageCount: pageCount,
    sides: sides,
    firstPageIsAttack: firstPageIsAttack,
    agents: agents,
    agentsInOrder: agentsInOrder,
    itemCount: itemCount,
    readability: readability,
    elsewhere: elsewhere,
    tallies: tallies,
    sync: sync,
  );

  StrategySummary withHeader(ReadableStrategy strategy) => StrategySummary._(
    publicId: publicId,
    name: strategy.name,
    mapData: strategy.mapData,
    folderPublicId: strategy.folderPublicId,
    createdAt: strategy.createdAt,
    updatedAt: strategy.updatedAt,
    pageCount: pageCount,
    sides: sides,
    firstPageIsAttack: firstPageIsAttack,
    agents: agents,
    agentsInOrder: agentsInOrder,
    itemCount: itemCount,
    readability: readability,
    elsewhere: elsewhere,
    tallies: tallies,
    sync: sync,
  );

  Map<String, Object?> toJson() => {
    'summaryVersion': summaryVersion,
    'publicId': publicId,
    'name': name,
    'mapData': mapData,
    if (folderPublicId != null) 'folderPublicId': folderPublicId,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
    'pageCount': pageCount,
    'sides': sides.name,
    'firstPageIsAttack': ?firstPageIsAttack,
    'agents': agents,
    'agentsInOrder': agentsInOrder,
    'itemCount': itemCount,
    'damagedRows': switch (readability) {
      AllReadable() => 0,
      SomeUnreadable(:final damaged) => damaged,
    },
    'newerRows': switch (readability) {
      AllReadable() => 0,
      SomeUnreadable(:final newer) => newer,
    },
    'elsewhere': elsewhere.toJson(),
    'tallies': {
      for (final page in tallies.keys.sorted()) page: tallies[page]!.toJson(),
    },
    if (sync case KeptInCloud(:final owner, :final tally))
      'cloud': {
        'tally': tally.toJson(),
        'rowsVersion': cloudRowVersion,
        ..._ownerJson(owner),
      },
    if (sync case CloudUnverified(:final owner))
      'cloud': {
        'unverified': true,
        'rowsVersion': cloudRowVersion,
        ..._ownerJson(owner),
      },
  };

  static Decoded<StrategySummary> decode(Object? json) =>
      JsonFields.read(json, 'strategy summary', (fields) {
        if (fields.whole('summaryVersion') != summaryVersion) {
          fields.reject('a summary version this build does not read');
        }
        final publicId = fields.string('publicId');
        final name = fields.string('name');
        final mapData = fields.string('mapData');
        final folderPublicId = fields.optionalString('folderPublicId');
        final createdAt = fields.time('createdAt');
        final updatedAt = fields.time('updatedAt');
        final pageCount = fields.whole('pageCount');
        final sides = Sides.values.asNameMap()[fields.json['sides']];
        if (sides == null) fields.reject('expected sides');
        final agents = fields.json['agents'];
        if (agents is! List<Object?> || agents.any((a) => a is! String)) {
          fields.reject('expected agents');
        }
        final agentsInOrder = fields.json['agentsInOrder'];
        if (agentsInOrder is! List<Object?> ||
            agentsInOrder.any((a) => a is! String)) {
          fields.reject('expected agents in order');
        }
        final firstPageIsAttack = fields.json['firstPageIsAttack'];
        if (fields.json.containsKey('firstPageIsAttack') &&
            firstPageIsAttack is! bool) {
          fields.reject('expected the first page\'s side');
        }
        final itemCount = fields.whole('itemCount');
        final damaged = fields.whole('damagedRows');
        final newer = fields.whole('newerRows');
        final elsewhere = fields.decoded('elsewhere', PageTally.decode);
        final cloud = fields.optionalDecoded('cloud', _cloudSync);
        final tallies = <String, PageTally>{};
        for (final MapEntry(:key, :value)
            in fields.object('tallies').raw.entries) {
          switch (PageTally.decode(adoptJson(value))) {
            case Read(value: final tally):
              tallies[key] = tally;
            case CouldNotRead(:final problem):
              fields.reject(problem);
          }
        }
        return () => StrategySummary._(
          publicId: publicId,
          name: name,
          mapData: mapData,
          folderPublicId: folderPublicId,
          createdAt: createdAt,
          updatedAt: updatedAt,
          pageCount: pageCount,
          sides: sides!,
          firstPageIsAttack: firstPageIsAttack as bool?,
          agents: (agents! as List<Object?>).cast<String>(),
          agentsInOrder: (agentsInOrder! as List<Object?>).cast<String>(),
          itemCount: itemCount,
          readability: damaged == 0 && newer == 0
              ? const AllReadable()
              : SomeUnreadable(damaged: damaged, newer: newer),
          elsewhere: elsewhere!,
          tallies: tallies,
          sync: cloud ?? const KeptHere(),
        );
      });

  static Map<String, Object?> _ownerJson(CloudOwner owner) => switch (owner) {
    OwnedBy(:final account) => {'account': account.subject},
    OwnerUnreadable() => const {},
  };

  static Decoded<KeptInCloud> _cloudSync(Object? json) =>
      JsonFields.read(json, 'cloud sync', (fields) {
        final version = fields.whole('rowsVersion');
        if (version > cloudRowVersion) {
          return () => KeptInCloud(
            const OwnerUnreadable(),
            Tally(standing: Standing.held, unreadable: 1),
          );
        }
        final tally = fields.decoded('tally', Tally.decode);
        final account = fields.optionalString('account');
        if (account != null && account.isEmpty) {
          fields.reject('expected the account the work is for');
        }
        if (account == null && tally?.standing != Standing.held) {
          fields.reject('a cloud strategy whose account is not held');
        }
        return () => KeptInCloud(
          account == null || account.isEmpty
              ? const OwnerUnreadable()
              : OwnedBy(Account(account)),
          tally!,
        );
      });

  @override
  bool operator ==(Object other) =>
      other is StrategySummary && sameJson(toJson(), other.toJson());

  @override
  int get hashCode => canonicalJson(toJson()).hashCode;
}
