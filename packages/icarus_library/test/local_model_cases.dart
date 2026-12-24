import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/src/page_copy.dart';
import 'package:icarus_library/src/store/layout.dart' show draftArea;
import 'package:test/test.dart';

import 'local_ops_cases.dart' show Clock, openLocal, version;
import 'store_support.dart';
import 'support.dart';

typedef _Placed<P> = ({P payload, int sortIndex});

final class _Page {
  _Page({
    required this.id,
    required this.name,
    required this.isAutoNamed,
    required this.isAttack,
    required this.settings,
  });

  final String id;
  String name;
  bool? isAutoNamed;
  bool isAttack;
  PageSettings? settings;
  int placeWhenTrashed = 0;
  DateTime? trashedAt;
  final elements = <String, _Placed<ElementPayload>>{};
  final groups = <String, _Placed<LineupGroupPayload>>{};

  _Page copy() =>
      _Page(
          id: id,
          name: name,
          isAutoNamed: isAutoNamed,
          isAttack: isAttack,
          settings: settings,
        )
        ..placeWhenTrashed = placeWhenTrashed
        ..trashedAt = trashedAt
        ..elements.addAll(elements)
        ..groups.addAll(groups);

  Map<String, Object?> view(int sortIndex) => {
    'id': id,
    'name': name,
    'isAutoNamed': isAutoNamed,
    'isAttack': isAttack,
    'sortIndex': sortIndex,
    'settings': settings?.toJson(),
    if (trashedAt case final at?) ...{
      'deletedAt': at.millisecondsSinceEpoch,
      'restorableUntil': at.add(pageTrashRetention).millisecondsSinceEpoch,
    },
    'elements': {
      for (final MapEntry(:key, :value) in elements.entries)
        key: {'payload': value.payload.toJson(), 'sortIndex': value.sortIndex},
    },
    'groups': {
      for (final MapEntry(:key, :value) in groups.entries)
        key: {'payload': value.payload.toJson(), 'sortIndex': value.sortIndex},
    },
  };
}

int _clamp(int index, int maximum) => max(0, min(index, maximum));

final class _Model {
  _Model(this.name);

  factory _Model.of(StrategyRowSet rows) {
    final model = _Model(rows.strategy.name);
    final pages = rows.pages.cast<LivePage>().toList()
      ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
    for (final row in pages) {
      final page = _Page(
        id: row.publicId,
        name: row.name,
        isAutoNamed: row.isAutoNamed,
        isAttack: row.isAttack,
        settings:
            (rows.settingsOf(row.publicId)! as ReadablePageSettings).settings,
      );
      for (final element in rows.elementsOn(row.publicId)) {
        final live = element as LiveElement;
        page.elements[live.publicId] = (
          payload: live.payload,
          sortIndex: live.sortIndex,
        );
      }
      for (final group in rows.lineupGroupsOn(row.publicId)) {
        final live = group as LiveLineupGroup;
        page.groups[live.publicId] = (
          payload: live.payload,
          sortIndex: live.sortIndex,
        );
      }
      model.live.add(page);
    }
    return model;
  }

  String name;
  final live = <_Page>[];
  final trash = <String, _Page>{};

  _Model copy() => _Model(name)
    ..live.addAll(live.map((page) => page.copy()))
    ..trash.addAll({
      for (final MapEntry(:key, :value) in trash.entries) key: value.copy(),
    });

  Iterable<_Page> get every => [...live, ...trash.values];

  _Page page(String id) => every.firstWhere((page) => page.id == id);

  _Page holding(String elementId) =>
      every.firstWhere((page) => page.elements.containsKey(elementId));

  _Page holdingGroup(String groupId) =>
      every.firstWhere((page) => page.groups.containsKey(groupId));

  void place({_Page? added}) {
    for (final (index, page) in live.indexed) {
      if (!identical(page, added) && page.isAutoNamed == true) {
        page.name = 'Page ${index + 1}';
      }
    }
  }

  void add(_Page page, int sortIndex) {
    live.insert(_clamp(sortIndex, live.length), page);
    place(added: page);
  }

  void trashPage(String id, DateTime at) {
    final index = live.indexWhere((page) => page.id == id);
    final page = live.removeAt(index)
      ..placeWhenTrashed = index
      ..trashedAt = at;
    trash[id] = page;
    place();
  }

  void restore(String id) {
    final page = trash.remove(id)!..trashedAt = null;
    live.insert(_clamp(page.placeWhenTrashed, live.length), page);
    place();
  }

  void reorder(String id, int sortIndex) {
    final page = live.firstWhere((page) => page.id == id);
    final to = _clamp(sortIndex, live.length - 1);
    if (live.indexOf(page) == to) return;
    live
      ..remove(page)
      ..insert(to, page);
    place();
  }

  bool restorable(String id, DateTime now) =>
      now.isBefore(trash[id]!.trashedAt!.add(pageTrashRetention));

  void daysPassed(DateTime now) =>
      trash.removeWhere((id, _) => !restorable(id, now));

  StrategyRowSet rows() => StrategyRowSet(
    strategy: strategyRow(name: name),
    pages: [
      for (final (index, page) in live.indexed)
        LivePage(
          publicId: page.id,
          strategyPublicId: strategyId,
          name: page.name,
          sortIndex: index,
          isAttack: page.isAttack,
          revision: 1,
        ),
    ],
    elements: [
      for (final page in every)
        for (final MapEntry(:key, :value) in page.elements.entries)
          LiveElement(
            publicId: key,
            pagePublicId: page.id,
            payload: value.payload,
            sortIndex: value.sortIndex,
            revision: 1,
          ),
    ],
    lineupGroups: [
      for (final page in every)
        for (final MapEntry(:key, :value) in page.groups.entries)
          LiveLineupGroup(
            strategyPublicId: strategyId,
            publicId: key,
            pagePublicId: page.id,
            payload: value.payload,
            sortIndex: value.sortIndex,
            revision: 1,
          ),
    ],
  );

  Map<String, Object?> view() => {
    'name': name,
    'pages': [for (final (index, page) in live.indexed) page.view(index)],
    'trash': {
      for (final page in trash.values)
        page.id: page.view(page.placeWhenTrashed),
    },
  };
}

Map<String, Object?> _viewOf(StrategyRowSet rows) {
  Map<String, Object?> pageView(ReadablePageRow page) => {
    'id': page.publicId,
    'name': page.name,
    'isAutoNamed': page.isAutoNamed,
    'isAttack': page.isAttack,
    'sortIndex': page.sortIndex,
    'settings': switch (rows.settingsOf(page.publicId)) {
      ReadablePageSettings(:final settings) => settings?.toJson(),
      final other => fail('the settings of ${page.publicId} read as $other'),
    },
    if (page case ConfirmedTrashedPage(
      :final deletedAt,
      :final deletedBy,
      :final restorableUntil,
    )) ...{
      if (deletedBy is! DeletedByYou) 'deletedBy': deletedBy.toJson(),
      'deletedAt': deletedAt.millisecondsSinceEpoch,
      'restorableUntil': restorableUntil?.millisecondsSinceEpoch,
    },
    'elements': {
      for (final row in rows.elementsOn(page.publicId))
        row.publicId: switch (row) {
          LiveElement(:final payload, :final sortIndex) => {
            'payload': payload.toJson(),
            'sortIndex': sortIndex,
          },
          final other => fail('${row.publicId} read as $other'),
        },
    },
    'groups': {
      for (final row in rows.lineupGroupsOn(page.publicId))
        row.publicId: switch (row) {
          LiveLineupGroup(:final payload, :final sortIndex) => {
            'payload': payload.toJson(),
            'sortIndex': sortIndex,
          },
          final other => fail('${row.publicId} read as $other'),
        },
    },
  };
  final live = rows.pages.whereType<LivePage>().toList()
    ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
  final placed = {for (final page in rows.pages) page.publicId};
  for (final row in [...rows.elements, ...rows.lineupGroups]) {
    final page = switch (row) {
      ElementRow(:final pagePublicId) ||
      LineupGroupRow(:final pagePublicId) => pagePublicId,
      _ => '',
    };
    if (!placed.contains(page)) fail('${row.key} is on no page');
  }
  return {
    'name': rows.strategy.name,
    'pages': [for (final page in live) pageView(page)],
    'trash': {
      for (final page in rows.pages)
        if (page is! LivePage)
          page.publicId: switch (page) {
            final ConfirmedTrashedPage trashed => pageView(trashed),
            final other => fail('${page.publicId} read as $other'),
          },
    },
  };
}

StrategyRowSet _liveOf(StrategyRowSet rows) {
  bool live(String page) => rows.page(page) is LivePage;
  return StrategyRowSet(
    strategy: rows.strategy,
    pages: rows.pages.whereType<LivePage>(),
    settings: rows.settings.where((row) => live(row.pagePublicId)),
    elements: rows.elements.where((row) => live(row.pagePublicId)),
    lineupGroups: rows.lineupGroups.where((row) => live(row.pagePublicId)),
  );
}

void _expectOnlyTrashedPagesMarkedDeleted(MemoryStorage storage, String at) {
  for (final area in [sampleArea, draftArea(strategyId)]) {
    for (final MapEntry(:key, :value)
        in (storage.contents[area] ?? const {}).entries) {
      if (!key.contains('/')) continue;
      final row = jsonDecode(value) as Map<String, Object?>;
      if (row['deleted'] == true) {
        expect(key, startsWith('page/'), reason: '$at: $key is marked deleted');
      }
    }
  }
}

typedef _Step = ({List<StrategyOp> ops, void Function(_Model model) expected});

final class _Run {
  _Run(this.seed, {this.drafts = false}) : random = Random(seed);

  final int seed;
  final bool drafts;
  _Model? saved;
  Map<String, String>? savedRows;
  String? savedSummary;
  bool touched = false;
  int made = 0;
  int saves = 0;
  int discards = 0;
  int stops = 0;
  int opsOnDraft = 0;

  bool get drafting => saved != null;

  _Model get onDisk => saved ?? model;

  String? get _summaryOnDisk =>
      storage.contents['library']![summaryName(strategyId)];

  void _noteSaved() {
    saved = model.copy();
    savedRows = {...storage.contents[sampleArea]!};
    savedSummary = _summaryOnDisk;
    touched = false;
  }

  Future<void> draftStep(String at, int roll) async {
    switch (roll) {
      case 0 when drafting:
        final wrote = switch (await store.saveDraft(strategyId)) {
          Saved() => true,
          NothingToSave() => false,
          final other => fail('$at: ${describeSaving(other)}'),
        };
        expect(wrote, touched, reason: '$at, a save writes when edited');
        _noteSaved();
        saves++;
      case 1 when drafting:
        savedValue(await store.discardDraft(strategyId));
        model = saved!;
        saved = null;
        discards++;
      case 2 when drafting:
        await store.close();
        store = await openLocal(MemoryEngine(storage), clock: clock.call);
        expect(store.hasDraft(strategyId), isTrue, reason: at);
        stops++;
      case _ when !drafting:
        savedValue(await store.makeDraft(strategyId));
        _noteSaved();
        made++;
      case _:
        break;
    }
  }

  final Random random;
  final clock = Clock();
  final storage = MemoryStorage();
  late LibraryStore store;
  late _Model model;
  late StrategyRowSet rows;
  int opsTaken = 0;
  int restoresChecked = 0;
  int restoresRefused = 0;
  int purged = 0;
  final kinds = <String>{};

  T any<T>(Iterable<T> from) => from.elementAt(random.nextInt(from.length));

  int get revision => rows.strategy.revision;

  ElementPayload agentAt(String id) => agentPayload(id, {
    'type': any(const ['jett', 'sova', 'omen', 'kayo']),
    'position': {'dx': random.nextInt(900), 'dy': random.nextInt(900)},
  });

  _Step? step(String opId) {
    final live = model.live;
    final elements = [
      for (final page in live)
        for (final id in page.elements.keys) (page, id),
    ];
    final groups = [
      for (final page in live)
        for (final id in page.groups.keys) (page, id),
    ];
    LiveElement stored(String id) => rows.element(id)! as LiveElement;
    LiveLineupGroup storedGroup(String id) =>
        rows.lineupGroup(id)! as LiveLineupGroup;
    switch (random.nextInt(21)) {
      case 0:
        final name = 'Strategy $opId';
        return (
          ops: [
            StrategyPatchOp(
              opId: opId,
              expectedStrategyRevision: revision,
              name: name,
            ),
          ],
          expected: (model) => model.name = name,
        );
      case 1 || 2:
        final copied = random.nextBool() ? any(live).id : null;
        final sortIndex = random.nextInt(live.length + 2);
        final page = _Page(
          id: 'page-$opId',
          name: 'Named $opId',
          isAutoNamed: any(const [null, true, false]),
          isAttack: random.nextBool(),
          settings: random.nextBool() ? defaultSettings : null,
        );
        return (
          ops: [
            PageAddOp(
              opId: opId,
              pagePublicId: page.id,
              sortIndex: sortIndex,
              expectedStrategyRevision: revision,
              name: page.name,
              isAutoNamed: page.isAutoNamed,
              isAttack: page.isAttack,
              settings: page.settings,
              copyContentFromPagePublicId: copied,
            ),
          ],
          expected: (model) {
            if (copied != null) {
              final before = model.rows();
              for (final row in PageCopy(opId, before).content(
                before.elementsOn(copied),
                before.lineupGroupsOn(copied),
                page.id,
              )) {
                switch (row) {
                  case LiveElement(:final payload, :final sortIndex):
                    page.elements[row.publicId] = (
                      payload: payload,
                      sortIndex: sortIndex,
                    );
                  case LiveLineupGroup(:final payload, :final sortIndex):
                    page.groups[row.publicId] = (
                      payload: payload,
                      sortIndex: sortIndex,
                    );
                  case final other:
                    fail('$opId copied $other');
                }
              }
            }
            model.add(page, sortIndex);
          },
        );
      case 3:
        final page = any(live);
        final name = 'Renamed $opId';
        final isAutoNamed = any(const [null, true, false]);
        final isAttack = random.nextBool();
        return (
          ops: [
            PagePatchOp(
              opId: opId,
              pagePublicId: page.id,
              expectedPageRevision: (rows.page(page.id)! as LivePage).revision,
              name: name,
              isAutoNamed: isAutoNamed,
              isAttack: isAttack,
            ),
          ],
          expected: (model) => model.page(page.id)
            ..name = name
            ..isAutoNamed = isAutoNamed ?? page.isAutoNamed
            ..isAttack = isAttack,
        );
      case 4 || 5 when live.length > 1:
        final page = any(live);
        final at = clock.now;
        return (
          ops: [
            PageDeleteOp(
              opId: opId,
              pagePublicId: page.id,
              expectedStrategyRevision: revision,
            ),
          ],
          expected: (model) => model.trashPage(page.id, at),
        );
      case 6 || 7
          when model.trash.keys.any((id) => model.restorable(id, clock.now)):
        final id = any(
          model.trash.keys.where((id) => model.restorable(id, clock.now)),
        );
        return (
          ops: [PageRestoreOp(opId: opId, pagePublicId: id)],
          expected: (model) => model.restore(id),
        );
      case 8:
        final page = any(live);
        final sortIndex = random.nextInt(live.length + 1);
        return (
          ops: [
            PageReorderOp(
              opId: opId,
              pagePublicId: page.id,
              sortIndex: sortIndex,
              expectedStrategyRevision: revision,
            ),
          ],
          expected: (model) => model.reorder(page.id, sortIndex),
        );
      case 9:
        final page = any(live);
        final settings = PageSettings(
          agentSize: 1.0 + random.nextInt(4),
          abilitySize: 1.0 + random.nextInt(4),
          useNeutralTeamColors: random.nextBool(),
        );
        return (
          ops: [
            PageSettingsPatchOp(
              opId: opId,
              pagePublicId: page.id,
              settings: settings,
              expectedPageSettingsRevision:
                  (rows.settingsOf(page.id)! as ReadablePageSettings).revision,
            ),
          ],
          expected: (model) => model.page(page.id).settings = settings,
        );
      case 10 || 11:
        final page = any(live);
        final id = 'item-$opId';
        final payload = agentAt(id);
        final sortIndex = random.nextInt(8);
        return (
          ops: [
            ElementAddOp(
              opId: opId,
              elementPublicId: id,
              pagePublicId: page.id,
              payload: payload,
              sortIndex: sortIndex,
            ),
          ],
          expected: (model) => model.page(page.id).elements[id] = (
            payload: payload,
            sortIndex: sortIndex,
          ),
        );
      case 12 when elements.isNotEmpty:
        final (page, id) = any(elements);
        final payload = stored(id).payload.withData({
          ...stored(id).payload.data.toMap(),
          'position': {'dx': random.nextInt(900), 'dy': random.nextInt(900)},
        });
        final sortIndex = random.nextBool() ? random.nextInt(8) : null;
        return (
          ops: [
            ElementPatchOp(
              opId: opId,
              elementPublicId: id,
              expectedElementRevision: stored(id).revision,
              payload: payload,
              sortIndex: sortIndex,
            ),
          ],
          expected: (model) => model.page(page.id).elements[id] = (
            payload: payload,
            sortIndex: sortIndex ?? page.elements[id]!.sortIndex,
          ),
        );
      case 13 when elements.isNotEmpty && live.length > 1:
        final (page, id) = any(elements);
        final other = any(live.where((to) => to.id != page.id));
        return (
          ops: [
            ElementPatchOp(
              opId: opId,
              elementPublicId: id,
              expectedElementRevision: stored(id).revision,
              pagePublicId: other.id,
            ),
          ],
          expected: (model) => model.page(other.id).elements[id] = model
              .page(page.id)
              .elements
              .remove(id)!,
        );
      case 14 when elements.isNotEmpty:
        final (page, id) = any(elements);
        return (
          ops: [
            ElementDeleteOp(
              opId: opId,
              elementPublicId: id,
              pagePublicId: page.id,
              expectedElementRevision: stored(id).revision,
            ),
          ],
          expected: (model) => model.page(page.id).elements.remove(id),
        );
      case 15 when elements.isNotEmpty:
        final (page, id) = any(elements);
        final sortIndex = random.nextInt(8);
        return (
          ops: [
            ElementReorderOp(
              opId: opId,
              elementPublicId: id,
              pagePublicId: page.id,
              sortIndex: sortIndex,
              expectedElementRevision: stored(id).revision,
            ),
          ],
          expected: (model) => model.page(page.id).elements[id] = (
            payload: page.elements[id]!.payload,
            sortIndex: sortIndex,
          ),
        );
      case 16:
        final page = any(live);
        final id = 'group-$opId';
        final payload = lineupPayload(id);
        final sortIndex = random.nextInt(4);
        return (
          ops: [
            LineupGroupAddOp(
              opId: opId,
              lineupPublicId: id,
              pagePublicId: page.id,
              payload: payload,
              sortIndex: sortIndex,
            ),
          ],
          expected: (model) => model.page(page.id).groups[id] = (
            payload: payload,
            sortIndex: sortIndex,
          ),
        );
      case 17 when groups.isNotEmpty:
        final (page, id) = any(groups);
        final data =
            (jsonDecode(jsonEncode(storedGroup(id).payload.toJson()))
                    as Map<String, Object?>)['data']!
                as Map<String, Object?>;
        final payload = storedGroup(id).payload.withData({
          ...data,
          'links': [
            for (final link in data['links']! as List<Object?>)
              {...link! as Map<String, Object?>, 'notes': 'note $opId'},
          ],
        });
        final sortIndex = random.nextBool() ? random.nextInt(4) : null;
        return (
          ops: [
            LineupGroupPatchOp(
              opId: opId,
              lineupPublicId: id,
              expectedLineupRevision: storedGroup(id).revision,
              payload: payload,
              sortIndex: sortIndex,
            ),
          ],
          expected: (model) => model.page(page.id).groups[id] = (
            payload: payload,
            sortIndex: sortIndex ?? page.groups[id]!.sortIndex,
          ),
        );
      case 18 when groups.isNotEmpty:
        final (page, id) = any(groups);
        if (random.nextBool()) {
          return (
            ops: [
              LineupGroupDeleteOp(
                opId: opId,
                lineupPublicId: id,
                pagePublicId: page.id,
                expectedLineupRevision: storedGroup(id).revision,
              ),
            ],
            expected: (model) => model.page(page.id).groups.remove(id),
          );
        }
        final sortIndex = random.nextInt(4);
        return (
          ops: [
            LineupGroupReorderOp(
              opId: opId,
              lineupPublicId: id,
              pagePublicId: page.id,
              sortIndex: sortIndex,
              expectedLineupRevision: storedGroup(id).revision,
            ),
          ],
          expected: (model) => model.page(page.id).groups[id] = (
            payload: page.groups[id]!.payload,
            sortIndex: sortIndex,
          ),
        );
      case 19 when elements.isNotEmpty:
        final (page, id) = any(elements);
        final to = any(live);
        final payload = agentAt(id);
        final passing = 'passing-$opId';
        return (
          ops: [
            ElementDeleteOp(
              opId: '$opId-delete',
              elementPublicId: id,
              pagePublicId: page.id,
              expectedElementRevision: stored(id).revision,
            ),
            ElementAddOp(
              opId: '$opId-add',
              elementPublicId: id,
              pagePublicId: to.id,
              payload: payload,
              sortIndex: 2,
            ),
            ElementAddOp(
              opId: '$opId-passing',
              elementPublicId: passing,
              pagePublicId: to.id,
              payload: agentAt(passing),
              sortIndex: 0,
            ),
            ElementDeleteOp(
              opId: '$opId-passed',
              elementPublicId: passing,
              pagePublicId: to.id,
              expectedElementRevision: 1,
            ),
          ],
          expected: (model) {
            model.page(page.id).elements.remove(id);
            model.page(to.id).elements[id] = (payload: payload, sortIndex: 2);
          },
        );
      case _:
        return null;
    }
  }

  Future<void> refusedOnTrash(String at) async {
    final onTrash = [
      for (final page in model.trash.values)
        for (final id in page.elements.keys) (page, id),
    ];
    if (onTrash.isEmpty) return;
    final (page, id) = any(onTrash);
    final before = editable(storage.contents);
    for (final op in <StrategyOp>[
      ElementDeleteOp(
        opId: '$at-on-trash',
        elementPublicId: id,
        pagePublicId: page.id,
        expectedElementRevision: (rows.element(id)! as LiveElement).revision,
      ),
      ElementAddOp(
        opId: '$at-onto-trash',
        elementPublicId: 'late-$at',
        pagePublicId: page.id,
        payload: agentAt('late-$at'),
        sortIndex: 0,
      ),
    ]) {
      expect(
        await store.commit(strategyId, op, draft: drafting),
        isA<Refused<Committed, CommitRefusal>>(),
        reason: '$at: ${op.opId}',
      );
    }
    expect(sameContents(storage.contents, before), isTrue, reason: at);
  }

  Future<void> daysPass(String at) async {
    await store.close();
    clock.now = clock.now.add(Duration(days: 1 + random.nextInt(25)));
    final trashed = onDisk.trash.length;
    onDisk.daysPassed(clock.now);
    store = await openLocal(MemoryEngine(storage), clock: clock.call);
    switch (await store.purgeExpiredTrash()) {
      case Saved(:final value):
        expect(value, trashed - onDisk.trash.length, reason: at);
        purged += value;
        if (drafting) {
          savedRows = {...storage.contents[sampleArea]!};
          savedSummary = _summaryOnDisk;
          touched = true;
        }
      case NothingToSave():
        expect(onDisk.trash.length, trashed, reason: at);
      case final other:
        fail('$at: ${describeSaving(other)}');
    }
  }

  Future<void> check(String at) async {
    rows = await rowsIn(store, strategyId, draft: drafting);
    expect(_viewOf(rows), model.view(), reason: '$at, as the store holds it');
    final kept = drafting ? await rowsIn(store, strategyId) : rows;
    if (drafting) {
      expect(_viewOf(kept), saved!.view(), reason: '$at, under the draft');
      expect(
        storage.contents[sampleArea],
        savedRows,
        reason: '$at, saved rows',
      );
      expect(_summaryOnDisk, savedSummary, reason: '$at, saved summary');
      expect(
        await store.draftStanding(strategyId),
        isA<Done<DraftStanding>>().having(
          (done) => done.value,
          'standing',
          touched ? DraftStanding.differs : DraftStanding.same,
        ),
        reason: at,
      );
    } else {
      expect(store.hasDraft(strategyId), isFalse, reason: at);
      expect(storage.contents.keys, isNot(contains(draftArea(strategyId))));
    }
    final summary = store.summaryOf(strategyId)!;
    expect(summary.pageCount, onDisk.live.length, reason: at);
    expect(
      summary.itemCount,
      onDisk.live.fold<int>(0, (sum, page) => sum + page.elements.length),
      reason: at,
    );
    _expectOnlyTrashedPagesMarkedDeleted(storage, at);

    final before = editable(storage.contents);
    final live = _liveOf(kept);
    expect(
      await store.putStrategy(live, writtenAt: version),
      isA<NothingToSave<LibraryEdited, LibraryRefusal>>(),
      reason: '$at, saved whole',
    );
    final page = any(live.pages);
    expect(
      await store.putPages(
        StrategyRowSet(
          strategy: live.strategy,
          pages: live.pages,
          settings: live.settings,
          elements: live.elementsOn(page.publicId),
          lineupGroups: live.lineupGroupsOn(page.publicId),
        ),
        content: {page.publicId},
        writtenAt: version,
      ),
      isA<NothingToSave<LibraryEdited, LibraryRefusal>>(),
      reason: '$at, ${page.publicId} saved',
    );
    expect(sameContents(storage.contents, before), isTrue, reason: at);

    final reopened = await openLocal(
      MemoryEngine(MemoryStorage(storage.contents)),
      clock: clock.call,
    );
    expect(
      _viewOf(await rowsIn(reopened, strategyId, draft: drafting)),
      model.view(),
      reason: '$at, read from disk',
    );
    await reopened.unload(strategyId);
    expect(
      await reopened.rebuildSummary(strategyId),
      isA<NothingToSave<StrategySummary, CommitRefusal>>(),
      reason: '$at, the stored summary',
    );
    await reopened.close();
    if (drafting) {
      final saving = MemoryStorage(storage.contents);
      final branch = await openLocal(MemoryEngine(saving), clock: clock.call);
      await branch.saveDraft(strategyId);
      expect(
        _viewOf(await rowsIn(branch, strategyId)),
        model.view(),
        reason: '$at, saved after a stop',
      );
      expect(
        saving.contents[sampleArea],
        saving.contents[draftArea(strategyId)],
        reason: '$at, saved after a stop',
      );
      await branch.unload(strategyId);
      expect(
        await branch.rebuildSummary(strategyId),
        isA<NothingToSave<StrategySummary, CommitRefusal>>(),
        reason: '$at, the summary a save after a stop stored',
      );
      savedValue(await branch.discardDraft(strategyId));
      expect(saving.contents.keys, isNot(contains(draftArea(strategyId))));
      await branch.close();

      final dropping = MemoryStorage(storage.contents);
      final other = await openLocal(MemoryEngine(dropping), clock: clock.call);
      savedValue(await other.discardDraft(strategyId));
      expect(dropping.contents[sampleArea], savedRows, reason: at);
      expect(dropping.contents.keys, isNot(contains(draftArea(strategyId))));
      expect(
        _viewOf(await rowsIn(other, strategyId)),
        saved!.view(),
        reason: '$at, discarded after a stop',
      );
      await other.close();
    }

    for (final id in model.trash.keys) {
      final branch = await openLocal(
        MemoryEngine(MemoryStorage(storage.contents)),
        clock: clock.call,
      );
      final restored = await branch.commit(
        strategyId,
        PageRestoreOp(opId: '$at-restore-$id', pagePublicId: id),
        draft: drafting,
      );
      if (model.restorable(id, clock.now)) {
        savedValue(restored);
        expect(
          _viewOf(await rowsIn(branch, strategyId, draft: drafting)),
          (model.copy()..restore(id)).view(),
          reason: '$at, $id restored',
        );
        restoresChecked++;
      } else {
        expect(
          restored,
          isA<Refused<Committed, CommitRefusal>>(),
          reason: '$at, $id restored after its time',
        );
        expect(
          _viewOf(await rowsIn(branch, strategyId, draft: drafting)),
          model.view(),
          reason: '$at, $id not restored',
        );
        restoresRefused++;
      }
      await branch.close();
    }
  }

  Future<void> run(int steps) async {
    store = await openLocal(MemoryEngine(storage), clock: clock.call);
    savedValue(
      await store.editLibrary([
        AddStrategy(sampleStrategy(), writtenAt: version),
      ]),
    );
    model = _Model.of(sampleStrategy());
    await check('seed $seed at the start');
    for (var index = 0; index < steps; index++) {
      final at = 'seed $seed step $index';
      clock.now = clock.now.add(const Duration(minutes: 1));
      if (random.nextInt(14) == 0) {
        if (random.nextBool()) {
          await daysPass(at);
        } else {
          clock.now = clock.now.add(Duration(days: 1 + random.nextInt(25)));
        }
        await check('$at, after days passed');
        continue;
      }
      if (drafts && random.nextInt(5) == 0) {
        final roll = random.nextInt(4);
        await draftStep(at, roll);
        await check('$at, draft step $roll');
        continue;
      }
      final next = step('s$seed-$index');
      if (next == null) continue;
      final result = await store.commitAll(
        strategyId,
        next.ops,
        draft: drafting,
      );
      switch (result) {
        case Saved() || NothingToSave():
          if (result is Saved) touched = true;
          if (drafting) opsOnDraft += next.ops.length;
          next.expected(model);
          opsTaken += next.ops.length;
          kinds.addAll(next.ops.map((op) => op.type.name));
        case final other:
          fail('$at: ${next.ops.first.type}: ${describeSaving(other)}');
      }
      await check('$at (${next.ops.map((op) => op.type.name).join(', ')})');
      await refusedOnTrash(at);
    }
    await store.close();
  }
}

Future<({int ops, int restores, int refused, int purged, Set<String> kinds})>
runSeed(int seed, int steps) async {
  final run = _Run(seed);
  await run.run(steps);
  return (
    ops: run.opsTaken,
    restores: run.restoresChecked,
    refused: run.restoresRefused,
    purged: run.purged,
    kinds: run.kinds,
  );
}

Future<void> _runSeeds(int seeds, int steps, {int first = 1}) async {
  var ops = 0;
  var restores = 0;
  var refused = 0;
  var purged = 0;
  final kinds = <String>{};
  for (var seed = first; seed < first + seeds; seed++) {
    final ran = await runSeed(seed, steps);
    ops += ran.ops;
    restores += ran.restores;
    refused += ran.refused;
    purged += ran.purged;
    kinds.addAll(ran.kinds);
  }
  stdout.writeln(
    '$seeds seeds: $ops ops taken, $restores restores of a trashed page '
    'checked, $refused restores after its time refused, $purged trashed '
    'pages purged',
  );
  expect(kinds, {for (final type in OpType.values) type.name});
  expect(ops, greaterThan(seeds * steps ~/ 2));
  expect(restores, greaterThan(seeds * steps ~/ 4));
  expect(refused, greaterThan(0));
  expect(purged, greaterThan(0));
}

Future<void> _runDraftSeeds(int seeds, int steps, {int first = 1}) async {
  var made = 0;
  var saves = 0;
  var discards = 0;
  var stops = 0;
  var onDraft = 0;
  var ops = 0;
  for (var seed = first; seed < first + seeds; seed++) {
    final run = _Run(seed, drafts: true);
    await run.run(steps);
    made += run.made;
    saves += run.saves;
    discards += run.discards;
    stops += run.stops;
    onDraft += run.opsOnDraft;
    ops += run.opsTaken;
  }
  stdout.writeln(
    '$seeds seeds with drafts: $ops ops taken, $onDraft of them on a draft, '
    '$made drafts made, $saves saved, $discards discarded, $stops stops '
    'with a draft open',
  );
  expect(onDraft, greaterThan(seeds * steps ~/ 8));
  expect(ops - onDraft, greaterThan(seeds * steps ~/ 8));
  for (final count in [made, saves, discards, stops]) {
    expect(count, greaterThan(seeds));
  }
}

void main() {
  test(
    'smoke: the same runs with a draft made, edited, saved, discarded and '
    'left by a stop along the way: the saved strategy never changes under '
    'a draft, a save leaves it as the draft, a discard as it was',
    () => _runDraftSeeds(12, 90),
  );

  test(
    'smoke: random runs of every op type on a local strategy read back as '
    'the model, save whole with nothing written, leave no row marked '
    'deleted but a trashed page, and restore each trashed page as it '
    'was',
    () => _runSeeds(12, 70),
  );

  final seeds =
      int.tryParse(Platform.environment['LOCAL_MODEL_SEEDS'] ?? '') ?? 300;
  final third = (seeds / 3).ceil();
  for (var part = 1; part <= 3; part++) {
    final first = 1 + third * (part - 1);
    final range = 'seeds $first to ${first + third - 1}';
    final tags = ['stress', 'local-$part'];

    test(
      'the same with drafts over $range',
      () => _runDraftSeeds(third, 140, first: first),
      timeout: const Timeout(Duration(minutes: 30)),
      tags: tags,
    );

    test(
      'the same over $range',
      () => _runSeeds(third, 140, first: first),
      timeout: const Timeout(Duration(minutes: 20)),
      tags: tags,
    );
  }
}
