part of '../drive_cloud_store.dart';

Future<String> breakConvexSignIn() async {
  await ConvexClient.instance.setAuthWithRefresh(
    fetchToken: () async => 'a-token-the-server-refuses',
  );
  return 'CLOUDSTORE the Convex client holds a token the server refuses; '
      'it counts itself signed in: ${ConvexClient.instance.isAuthenticated}';
}

Future<String> storeAdd(
  ProviderContainer c,
  String itemId, {
  required String kind,
  required (double, double) at,
  int page = 0,
}) async {
  final store = _storeOf(c);
  final strategyId = storedCloudStrategy(c);
  final read = await store.readStrategy(strategyId);
  if (read is! Found<StrategyContent> ||
      _livePages(read.value).length <= page) {
    throw StateError('the store holds no live page $page of $strategyId: '
        '$read');
  }
  final pagePublicId = _livePages(read.value)[page].publicId;
  final position = Offset(at.$1, at.$2);
  final PageItem item = switch (kind) {
    'agent' => AgentItem(
        PlacedAgent(type: AgentType.jett, position: position, id: itemId),
      ),
    'smoke' => AbilityItem(
        PlacedAbility(
          data: AgentData.agents[AgentType.brimstone]!.abilities[2],
          position: position,
          id: itemId,
          isAlly: true,
        ),
      ),
    _ => throw StateError('no item kind $kind'),
  };
  final payload = switch (item.payload) {
    Read(:final value) => value,
    final other => throw StateError('$itemId has no payload: $other'),
  };
  final op = ElementAddOp(
    opId: const Uuid().v4(),
    elementPublicId: itemId,
    pagePublicId: pagePublicId,
    payload: payload,
    sortIndex: 1000 + Random().nextInt(1000),
  );
  final saved =
      await store.commitAllAs(_signedIn(c), strategyId, [op], seen: read.value);
  if (saved is! Saved) throw StateError('the store did not take it: $saved');
  return 'CLOUDSTORE committed ${op.opId}: add $kind $itemId to page $pagePublicId of '
      '$strategyId at (${at.$1}, ${at.$2})';
}

List<LivePage> _livePages(StrategyContent content) =>
    content.pages.whereType<LivePage>().toList()
      ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));

Future<String> storeAddPage(ProviderContainer c, {String? name}) async {
  final store = _storeOf(c);
  final strategyId = storedCloudStrategy(c);
  final read = await store.readStrategy(strategyId);
  if (read is! Found<StrategyContent>) {
    throw StateError('the store could not read $strategyId: $read');
  }
  final op = PageAddOp(
    opId: const Uuid().v4(),
    pagePublicId: const Uuid().v4(),
    sortIndex: _livePages(read.value).length,
    name: name,
    expectedStrategyRevision:
        (read.value.strategy.toJson()! as Map)['revision']! as int,
  );
  final saved =
      await store.commitAllAs(_signedIn(c), strategyId, [op], seen: read.value);
  if (saved is! Saved) throw StateError('the store did not take it: $saved');
  return 'CLOUDSTORE committed ${op.opId}: add page ${op.pagePublicId} to '
      '$strategyId with no editor open';
}

Future<String> storeRenamePage(
  ProviderContainer c,
  int index,
  String name,
) async {
  final store = _storeOf(c);
  final strategyId = storedCloudStrategy(c);
  final read = await store.readStrategy(strategyId);
  if (read is! Found<StrategyContent> ||
      _livePages(read.value).length <= index) {
    throw StateError('the store holds no live page $index of $strategyId: '
        '$read');
  }
  final page = _livePages(read.value)[index];
  final op = PagePatchOp(
    opId: const Uuid().v4(),
    pagePublicId: page.publicId,
    expectedPageRevision: page.revision,
    name: name,
  );
  final saved =
      await store.commitAllAs(_signedIn(c), strategyId, [op], seen: read.value);
  if (saved is! Saved) throw StateError('the store did not take it: $saved');
  return 'CLOUDSTORE committed ${op.opId}: page ${page.publicId} of '
      '$strategyId renamed to "$name" over revision ${page.revision}';
}

Future<String> storeWaitCopy(
  ProviderContainer c,
  String root,
  int index, {
  required Stopwatch since,
  required Duration within,
}) async {
  final strategyId = storedCloudStrategy(c);
  final until = DateTime.now().add(within);
  while (true) {
    final read = await _storeOf(c).readStrategy(strategyId);
    if (read is Found<StrategyContent> &&
        _livePages(read.value).length > index) {
      final pageId = _livePages(read.value)[index].publicId;
      final page = await _storeOf(c).readPage(strategyId, pageId);
      if (page is Found<PageContent>) {
        final copies = [
          for (final row in page.value.elements)
            if (row is LiveElement &&
                row.publicId != root &&
                pageCopyRoot(row.publicId) == root)
              row.publicId,
        ];
        if (copies.isNotEmpty) {
          return 'CLOUDSTORE the store holds ${copies.length} copy of $root '
              'on page $index ${since.elapsedMilliseconds} ms after the '
              'press';
        }
      }
    }
    if (DateTime.now().isAfter(until)) {
      throw StateError('the store holds no copy of $root on page $index '
          'after ${within.inSeconds} s');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<String> storeExpectPage(
  ProviderContainer c,
  int index, {
  required String? name,
  required bool? attack,
}) async {
  final strategyId = storedCloudStrategy(c);
  final read = await _storeOf(c).readStrategy(strategyId);
  if (read is! Found<StrategyContent> ||
      _livePages(read.value).length <= index) {
    throw StateError('the store holds no live page $index of $strategyId: '
        '$read');
  }
  final page = _livePages(read.value)[index];
  final shownAttack = c.read(mapProvider).isAttack;
  if ((name != null && page.name != name) ||
      (attack != null && (page.isAttack != attack || shownAttack != attack))) {
    throw StateError('page $index is "${page.name}", '
        '${page.isAttack ? 'attack' : 'defend'} in the store and '
        '${shownAttack ? 'attack' : 'defend'} on the canvas; expected '
        '"${name ?? page.name}", ${attack ?? page.isAttack}');
  }
  return 'CLOUDSTORE page $index is "${page.name}", '
      '${page.isAttack ? 'attack' : 'defend'} r${page.revision}, in the store '
      'and on the canvas';
}

Future<String> waitRefusedChangeSettled(
  ProviderContainer c,
  Duration within, {
  required int undone,
  required bool refused,
}) async {
  final until = DateTime.now().add(within);
  List<String> reports(String words) => [
        for (final entry in c.read(inAppDebugProvider))
          if (entry.source == 'strategy_page_source:store' &&
              entry.message.contains(words))
            entry.message,
      ];
  while (true) {
    final save = c.read(strategySaveStateProvider);
    final facts = save.storeOwned;
    if (facts == null) throw StateError('the open strategy is not store-owned');
    if (!facts.canvasAheadOfStore && !save.isDirty) break;
    if (DateTime.now().isAfter(until)) {
      throw StateError('the canvas was still ahead of the store after '
          '${within.inSeconds} s: ${reports('')}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  final refusals = reports('The store refused');
  final undid = reports('undid');
  if (undid.length != undone || (refused && refusals.isEmpty)) {
    throw StateError('expected ${refused ? 'a refusal and ' : ''}$undone '
        'undone; the store refused ${refusals.length} times and the canvas '
        'undid ${undid.length}: ${[...refusals, ...undid]}');
  }
  return 'CLOUDSTORE the store holds the canvas after ${refusals.length} '
      'refusals and ${undid.length} undone: ${[...refusals, ...undid]}';
}

Future<String> storeExpectPageOrder(
  ProviderContainer c,
  List<String> names,
  Duration within,
) async {
  final strategyId = storedCloudStrategy(c);
  final until = DateTime.now().add(within);
  while (true) {
    final read = await _storeOf(c).readStrategy(strategyId);
    final inStore = read is Found<StrategyContent>
        ? [for (final page in _livePages(read.value)) page.name]
        : const <String>[];
    final shell =
        await c.read(editorSubscriptionsProvider).readShell(strategyId);
    final onServer = [
      for (final page in [
        ...shell.pages
      ]..sort((a, b) => a.sortIndex.compareTo(b.sortIndex)))
        page.name,
    ];
    final drawn = c.read(drawnCloudPagesProvider)?.pages ?? const [];
    final onScreen = [for (final page in drawn) page.name];
    final listed = c.read(strategyPageSessionProvider).availablePageIds;
    final words = 'store $inStore, server $onServer, pages bar $onScreen';
    if (listEquals(inStore, names) &&
        listEquals(onServer, names) &&
        listEquals(onScreen, names) &&
        listEquals(listed, [for (final page in drawn) page.publicId])) {
      return 'CLOUDSTORE pages in order $names: $words';
    }
    if (DateTime.now().isAfter(until)) {
      throw StateError('the pages were not $names within '
          '${within.inSeconds} s: $words, session lists $listed');
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
}

Future<String> storeExpectMapTheme(
  ProviderContainer c,
  String map, {
  required String? theme,
  required Duration within,
}) async {
  final strategyId = storedCloudStrategy(c);
  final until = DateTime.now().add(within);
  while (true) {
    final stored = switch (await _storeOf(c).readStrategy(strategyId)) {
      Found(value: StrategyContent(strategy: final ReadableStrategy row)) => (
          row.mapData,
          row.themeProfileId
        ),
      _ => null,
    };
    final header =
        (await c.read(editorSubscriptionsProvider).readShell(strategyId))
            .header;
    final onServer = (header.mapData, header.themeProfileId);
    final onScreen = (
      Maps.mapNames[c.read(mapProvider).currentMap],
      c.read(strategyThemeProvider).profileId,
    );
    final words = 'store $stored, server $onServer, canvas $onScreen';
    if ([stored, onServer, onScreen].every((part) => part == (map, theme))) {
      return 'CLOUDSTORE map $map and theme $theme: $words';
    }
    if (DateTime.now().isAfter(until)) {
      throw StateError('the map and theme were not $map and $theme within '
          '${within.inSeconds} s: $words');
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
}

Future<String> storeExpectStrategyName(
  ProviderContainer c,
  String name, {
  required Duration within,
}) async {
  final strategyId = storedCloudStrategy(c);
  final until = DateTime.now().add(within);
  while (true) {
    final stored = switch (await _storeOf(c).readStrategy(strategyId)) {
      Found(value: StrategyContent(strategy: final ReadableStrategy row)) =>
        row.name,
      _ => null,
    };
    final onServer =
        (await c.read(editorSubscriptionsProvider).readShell(strategyId))
            .header
            .name;
    final onScreen = c.read(strategyProvider).strategyName;
    final words = 'store "$stored", server "$onServer", title "$onScreen"';
    if ([stored, onServer, onScreen].every((part) => part == name)) {
      return 'CLOUDSTORE the strategy is named "$name": $words';
    }
    if (DateTime.now().isAfter(until)) {
      throw StateError('the strategy was not named "$name" within '
          '${within.inSeconds} s: $words');
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
}

Future<String> storeExpectEveryPage(
  ProviderContainer c, {
  required bool? attack,
  required bool? neutral,
  bool sameSizes = false,
  required Duration within,
}) async {
  final strategyId = storedCloudStrategy(c);
  final store = _storeOf(c);
  final subscriptions = c.read(editorSubscriptionsProvider);
  final until = DateTime.now().add(within);
  while (true) {
    final apart = <String>[];
    final read = await store.readStrategy(strategyId);
    if (read is! Found<StrategyContent>) {
      throw StateError('the store does not show $strategyId: $read');
    }
    final pages = _livePages(read.value);
    final shell = await subscriptions.readShell(strategyId);
    final listed = {for (final page in shell.pages) page.publicId: page};
    final shownSizes = c.read(strategySettingsProvider);
    for (final page in pages) {
      final storedSettings =
          switch (await store.readPage(strategyId, page.publicId)) {
        Found(
          value: PageContent(
            settings: SettingsStored(
              row: ReadablePageSettings(:final settings?),
            ),
          ),
        ) =>
          settings,
        _ => null,
      };
      final storedNeutral = storedSettings?.useNeutralTeamColors;
      final served = await subscriptions.readPage(
        strategyPublicId: strategyId,
        pagePublicId: page.publicId,
      );
      final servedNeutral = served.content.settings?['useNeutralTeamColors'];
      final servedAttack = listed[page.publicId]?.isAttack;
      if (attack != null &&
          (page.isAttack != attack || servedAttack != attack)) {
        apart.add('"${page.name}" is ${page.isAttack ? 'attack' : 'defend'} '
            'in the store and $servedAttack on the server');
      }
      if (neutral != null &&
          (storedNeutral != neutral || servedNeutral != neutral)) {
        apart.add('"${page.name}" has neutral colours $storedNeutral in the '
            'store and $servedNeutral on the server');
      }
      final servedSizes = (
        served.content.settings?['agentSize'],
        served.content.settings?['abilitySize'],
      );
      if (sameSizes &&
          (storedSettings?.agentSize != shownSizes.agentSize ||
              storedSettings?.abilitySize != shownSizes.abilitySize ||
              servedSizes.$1 != shownSizes.agentSize ||
              servedSizes.$2 != shownSizes.abilitySize)) {
        apart.add('"${page.name}" has marker sizes '
            '${storedSettings?.agentSize}/${storedSettings?.abilitySize} in '
            'the store and ${servedSizes.$1}/${servedSizes.$2} on the server, not the '
            'canvas\'s ${shownSizes.agentSize}/${shownSizes.abilitySize}');
      }
    }
    if (listed.length != pages.length) {
      apart.add('the store lists ${pages.length} pages and the server '
          '${listed.length}');
    }
    final shownAttack = c.read(mapProvider).isAttack;
    final shownNeutral = c.read(strategySettingsProvider).useNeutralTeamColors;
    if (attack != null && shownAttack != attack) {
      apart.add('the canvas is ${shownAttack ? 'attack' : 'defend'}');
    }
    if (neutral != null && shownNeutral != neutral) {
      apart.add('the canvas has neutral colours $shownNeutral');
    }
    if (apart.isEmpty) {
      return 'CLOUDSTORE all ${pages.length} pages are '
          '${attack == null ? '' : attack ? 'attack ' : 'defend '}'
          '${neutral == null ? '' : 'with neutral colours $neutral '}'
          '${sameSizes ? 'with the canvas\'s marker sizes ${shownSizes.agentSize}/${shownSizes.abilitySize} ' : ''}'
          'in the store, on the server and on the canvas';
    }
    if (DateTime.now().isAfter(until)) {
      throw StateError('every page was not as expected within '
          '${within.inSeconds} s: ${apart.join('; ')}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
}

final _copiesRemembered = <String, Map<String, Object?>>{};

Future<String> storeCopiesOf(
  ProviderContainer c,
  String itemId, {
  required String pageName,
  required bool server,
  String? remember,
  String? expect,
}) async {
  final strategyId = storedCloudStrategy(c);
  final store = _storeOf(c);
  final read = await store.readStrategy(strategyId);
  if (read is! Found<StrategyContent>) {
    throw StateError('the store could not read $strategyId: $read');
  }
  final page = _livePages(read.value)
      .where((page) => page.name == pageName)
      .singleOrNull;
  if (page == null) {
    throw StateError('the store has no single live page "$pageName"');
  }
  bool copyOf(String id) => id != itemId && pageCopyRoot(id) == itemId;
  final content = await store.readPage(strategyId, page.publicId);
  if (content is! Found<PageContent>) {
    throw StateError('the store could not read "$pageName": $content');
  }
  final inStore = {
    for (final element in content.value.elements)
      if (element case LiveElement(:final publicId, :final payload)
          when copyOf(publicId))
        publicId: payload.data.toJson()['position'],
  };
  final onScreen =
      c.read(strategyPageSessionProvider).activePageId == page.publicId
          ? {
              for (final agent in c.read(agentProvider))
                if (copyOf(agent.id))
                  agent.id: {
                    'dx': agent.position.dx,
                    'dy': agent.position.dy,
                  },
            }
          : null;
  final onServer = server
      ? {
          for (final element
              in (await c.read(editorSubscriptionsProvider).readPage(
                        strategyPublicId: strategyId,
                        pagePublicId: page.publicId,
                      ))
                  .elements)
            if (!element.deleted && copyOf(element.publicId))
              element.publicId: (element.payload['data'] as Map?)?['position'],
        }
      : null;
  final words = 'CLOUDSTORE copies of $itemId on "$pageName": store $inStore, '
      'canvas ${onScreen ?? 'not shown'}, server ${onServer ?? 'not read'}';
  String key(Object? map) => canonicalCloudJsonEncode(map);
  if (inStore.length != 1) {
    throw StateError('$words; expected exactly one copy');
  }
  if (onScreen != null && key(onScreen) != key(inStore)) {
    throw StateError('$words; the canvas is not the store');
  }
  if (onServer != null && key(onServer) != key(inStore)) {
    throw StateError('$words; the server is not the store');
  }
  if (remember != null) _copiesRemembered[remember] = inStore;
  if (expect != null) {
    final remembered = _copiesRemembered[expect] ??
        (throw StateError('nothing remembered as $expect'));
    if (key(remembered) != key(inStore)) {
      throw StateError('$words; remembered as $expect: $remembered');
    }
  }
  return words;
}

typedef ExpectedStrategy = ({String id, String name});

typedef LaggingRow = ({String row, String why});

Future<ExpectedStrategy> expectStrategy(
  ProviderContainer c,
  Object which,
  Duration within,
) async {
  final ExpectedStrategy expected;
  switch (which) {
    case true:
      final header =
          c.read(remoteEditorSnapshotProvider).valueOrNull?.shell.header;
      if (header == null) throw StateError('no cloud strategy is open');
      expected = (id: header.publicId, name: header.name);
    case 'held':
      final strategyId = storedCloudStrategy(c);
      final library = _storeOf(c).library;
      expected = (
        id: strategyId,
        name: library is LibraryOpen
            ? library.list.strategies
                .firstWhere((summary) => summary.publicId == strategyId)
                .name
            : strategyId,
      );
    default:
      throw StateError('storeExpect takes true (the open strategy), "held" '
          'or "nothing"');
  }
  final sender = _sender(c);
  final until = DateTime.now().add(within);
  while (sender.adopting(expected.id) ||
      !_storedCloudStrategies(_storeOf(c)).contains(expected.id)) {
    if (DateTime.now().isAfter(until)) {
      throw StateError(
        '${expected.id} was not in the store within ${within.inSeconds} s; '
        'sender ${_senderWords(c)}',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return expected;
}

String holdSender(ProviderContainer c) {
  _sender(c).hold('held by the driver');
  return 'CLOUDSTORE sender held by the driver';
}

String releaseSender(ProviderContainer c) {
  _sender(c).release();
  return 'CLOUDSTORE sender released by the driver';
}

Future<String> storeMove(
  ProviderContainer c,
  String itemId,
  (double, double) by, {
  bool startingWith = false,
  bool merge = false,
}) async {
  final store = _storeOf(c);
  for (final strategyId in _storedCloudStrategies(store)) {
    final read = await store.readStrategy(strategyId);
    if (read is! Found<StrategyContent>) continue;
    for (final page in read.value.pages) {
      final content = await store.readPage(strategyId, page.publicId);
      if (content is! Found<PageContent>) continue;
      for (final element in content.value.elements) {
        if (element
            case LiveElement(
              :final publicId,
              :final payload,
              :final revision,
            )
            when startingWith
                ? publicId.startsWith(itemId)
                : publicId == itemId) {
          final data = payload.data.toJson();
          final at = data['position'];
          if (at is! Map) throw StateError('$itemId has no position');
          final position = {
            'dx': (at['dx'] as num).toDouble() + by.$1,
            'dy': (at['dy'] as num).toDouble() + by.$2,
          };
          final op = ElementPatchOp(
            opId: const Uuid().v4(),
            elementPublicId: publicId,
            expectedElementRevision: revision,
            payload: ElementPayload(
              kind: payload.kind,
              payloadVersion: payload.payloadVersion,
              data: {...data, 'position': position},
              unknownFields: payload.unknownFields.toJson(),
            ),
            merge: merge ? FieldMerge(fields: const ['position']) : null,
          );
          final saved = await store.commitAllAs(
            _signedIn(c),
            strategyId,
            [op],
            seen: content.value,
          );
          if (saved case Saved()) {
            return 'CLOUDSTORE committed ${op.opId}: $itemId of $strategyId '
                'to (${position['dx']}, ${position['dy']}) over revision '
                '$revision${merge ? ' as a field merge' : ' as a whole row'}';
          }
          throw StateError('the store did not take the move: $saved');
        }
      }
    }
  }
  throw StateError('the store holds no item $itemId');
}

Future<(String, LiveElement, PageContent)> _storedElement(
  LibraryStore store,
  String itemId,
) async {
  for (final strategyId in _storedCloudStrategies(store)) {
    final read = await store.readStrategy(strategyId);
    if (read is! Found<StrategyContent>) continue;
    for (final page in read.value.pages) {
      final content = await store.readPage(strategyId, page.publicId);
      if (content is! Found<PageContent>) continue;
      for (final element in content.value.elements) {
        if (element case final LiveElement live when live.publicId == itemId) {
          return (strategyId, live, content.value);
        }
      }
    }
  }
  throw StateError('the store holds no item $itemId');
}

Future<String> storeDelete(ProviderContainer c, String itemId) async {
  final store = _storeOf(c);
  final (strategyId, element, seen) = await _storedElement(store, itemId);
  final op = queue.ElementDeleteOp(
    opId: const Uuid().v4(),
    elementPublicId: element.publicId,
    pagePublicId: element.pagePublicId,
    expectedElementRevision: element.revision,
  );
  final saved =
      await store.commitAllAs(_signedIn(c), strategyId, [op], seen: seen);
  if (saved is! Saved) throw StateError('the store did not take it: $saved');
  return 'CLOUDSTORE committed ${op.opId}: delete $itemId of $strategyId over '
      'revision ${element.revision}';
}

Future<String> storeSetField(
  ProviderContainer c,
  String itemId,
  String field,
  Object? value,
) async {
  final store = _storeOf(c);
  final (strategyId, element, seen) = await _storedElement(store, itemId);
  final payload = element.payload;
  final op = ElementPatchOp(
    opId: const Uuid().v4(),
    elementPublicId: element.publicId,
    expectedElementRevision: element.revision,
    payload: ElementPayload(
      kind: payload.kind,
      payloadVersion: payload.payloadVersion,
      data: {...payload.data.toJson(), field: value},
      unknownFields: payload.unknownFields.toJson(),
    ),
    merge: FieldMerge(fields: [field]),
  );
  final saved =
      await store.commitAllAs(_signedIn(c), strategyId, [op], seen: seen);
  if (saved is! Saved) throw StateError('the store did not take it: $saved');
  return 'CLOUDSTORE committed ${op.opId}: $field of $itemId of $strategyId '
      'set to $value as a field merge over revision ${element.revision}';
}

Future<String> storeDeletePage(ProviderContainer c, int index) async {
  final store = _storeOf(c);
  final strategyId = storedCloudStrategy(c);
  final read = await store.readStrategy(strategyId);
  if (read is! Found<StrategyContent>) {
    throw StateError('the store could not read $strategyId: $read');
  }
  final pages = _livePages(read.value);
  if (index >= pages.length) {
    throw StateError(
      '$strategyId has ${pages.length} live pages, no page $index',
    );
  }
  final page = pages[index].publicId;
  final op = PageDeleteOp(
    opId: const Uuid().v4(),
    pagePublicId: page,
    expectedStrategyRevision:
        (read.value.strategy.toJson()! as Map)['revision']! as int,
  );
  final saved =
      await store.commitAllAs(_signedIn(c), strategyId, [op], seen: read.value);
  if (saved is! Saved) throw StateError('the store did not take it: $saved');
  _deletedThroughTheStore = (
    page: page,
    readsBefore: _sender(c).store.reports.length,
  );
  return 'CLOUDSTORE committed ${op.opId}: delete page $page of $strategyId '
      'with no editor open';
}

({String page, int readsBefore})? _deletedThroughTheStore;

String storeExpectNoReadOfDeletedPage(ProviderContainer c) {
  final deleted = _deletedThroughTheStore ??
      (throw StateError('no page was deleted through the store in this run'));
  final reads = [
    for (final report in _sender(c).store.reports.skip(deleted.readsBefore))
      if (report case ReadRecorded(:final read, :final why)
          when read.contains(deleted.page))
        '$read ($why)',
  ];
  if (reads.isNotEmpty) {
    throw StateError(
      'the store read page ${deleted.page} after deleting it: '
      '${reads.join('; ')}',
    );
  }
  return 'CLOUDSTORE no read of page ${deleted.page} since it was deleted';
}

Future<String> storeRestorePage(ProviderContainer c) async {
  final store = _storeOf(c);
  final strategyId = storedCloudStrategy(c);
  final read = await store.readStrategy(strategyId);
  if (read
      case Found(
        value: StrategyContent(:final pages, sync: final CloudStrategy cloud),
      )) {
    final drawn = [
      for (final page in pages)
        if (page is TrashedPage) page.publicId,
    ];
    final listed = [
      for (final page in trashOffered(cloud.queue.shown, pages, DateTime.now()))
        page.publicId,
    ];
    final candidates = {...drawn, ...listed};
    if (candidates.length != 1) {
      throw StateError(
        '$strategyId offers ${candidates.length} pages to restore, not one: '
        'drawn trashed $drawn, the page list\'s trash $listed',
      );
    }
    final page = candidates.single;
    final op = PageRestoreOp(opId: const Uuid().v4(), pagePublicId: page);
    final saved = await store.commitAllAs(
      _signedIn(c),
      strategyId,
      [op],
      seen: read.value,
    );
    if (saved is! Saved) throw StateError('the store did not take it: $saved');
    return 'CLOUDSTORE committed ${op.opId}: restore page $page of '
        '$strategyId, drawn from '
        '${drawn.contains(page) ? 'the row its delete left' : 'the page list\'s trash'}';
  }
  throw StateError('the store could not read $strategyId: $read');
}

Future<List<String>> storeKeepMine(ProviderContainer c) async {
  final store = _storeOf(c);
  final strategyId = storedCloudStrategy(c);
  final CloudStrategy cloud;
  switch (await store.readStrategy(strategyId)) {
    case Found(value: StrategyContent(sync: final CloudStrategy found)):
      cloud = found;
    case final other:
      throw StateError('the queue of $strategyId could not be read: $other');
  }
  final kept = <String>[];
  for (final entry in cloud.queue.entries) {
    if ((entry, cloud.views[entry.id]?.state)
        case (
          final PendingOp pending,
          NeedsUser(reason: RefusedAsPageDeleted()),
        )) {
      final replacement = switch (StrategyOp.decode({
        ...pending.op.toJson(),
        'opId': const Uuid().v4(),
      })) {
        Read(:final value) => value,
        CouldNotRead(:final problem) => throw StateError(problem),
      };
      final recorded = await store.record(_signedIn(c), strategyId, [
        UserKeptMine(
          pending.id,
          replacement,
          authored: const AuthoredNoRow(),
          shownVersion: serverVersionAsDrawn(cloud.queue, targetOf(pending.op)),
        ),
      ]);
      if (recorded case Saved(:final value)) {
        for (final outcome in value.outcomes) {
          if (outcome case ReportNotApplicable(:final why)) {
            throw StateError(
                'keep mine for ${pending.id} was not applied: $why');
          }
        }
      } else {
        throw StateError('keep mine for ${pending.id} was refused: $recorded');
      }
      kept.add('${pending.id} as ${replacement.opId}');
    }
  }
  if (kept.isEmpty) throw StateError('no entry was refused as page deleted');
  return [
    for (final each in kept) 'CLOUDSTORE kept mine for $each of $strategyId',
  ];
}

Future<String> storeDiscardUnreadable(ProviderContainer c) async {
  final strategyId = storedCloudStrategy(c);
  final discarded = await _storeOf(c).discardUnreadableQueue(
    _signedIn(c),
    strategyId,
    const DiscardsUnsentWork(),
  );
  if (discarded is! Saved) {
    throw StateError('the store did not discard the queue: $discarded');
  }
  return 'CLOUDSTORE discarded the unreadable queue of $strategyId';
}

Future<String> removeMember(ProviderContainer c) async {
  final strategyId =
      c.read(remoteEditorSnapshotProvider).valueOrNull?.shell.header.publicId;
  if (strategyId == null) throw StateError('no cloud strategy is open');
  final repository = c.read(convexStrategyRepositoryProvider);
  final members = (await repository.listShareMembers(
    targetType: 'strategy',
    targetPublicId: strategyId,
  ))
      .members;
  if (members.length != 1) {
    throw StateError('$strategyId has ${members.length} members, not one');
  }
  await repository.removeShareMember(
    targetType: 'strategy',
    targetPublicId: strategyId,
    memberId: members.single.memberId,
  );
  return 'CLOUDSTORE removed the teammate from $strategyId';
}

Future<String> setMemberRole(ProviderContainer c, String role) async {
  final strategyId =
      c.read(remoteEditorSnapshotProvider).valueOrNull?.shell.header.publicId;
  if (strategyId == null) throw StateError('no cloud strategy is open');
  final repository = c.read(convexStrategyRepositoryProvider);
  final members = (await repository.listShareMembers(
    targetType: 'strategy',
    targetPublicId: strategyId,
  ))
      .members;
  if (members.length != 1) {
    throw StateError('$strategyId has ${members.length} members, not one');
  }
  await repository.setShareMemberRole(
    targetType: 'strategy',
    targetPublicId: strategyId,
    memberId: members.single.memberId,
    role: role,
  );
  return 'CLOUDSTORE set the teammate\'s role on $strategyId to $role';
}
