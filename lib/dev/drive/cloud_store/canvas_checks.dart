part of '../drive_cloud_store.dart';

Future<String> expectCanvasIsTheStores(ProviderContainer c) async {
  final owner = c.read(storeOwnedProvider);
  final open = c.read(strategyProvider).strategyId;
  if (owner == null || owner.strategyId != open) {
    throw StateError('$open is not store-owned');
  }
  final page = c.read(strategyPageSessionProvider).activePageId;
  if (page == null) throw StateError('no page of $open is shown');
  final read = await owner.store.readPage(open!, page);
  final content = switch (read) {
    Found(:final value) => value,
    final other => throw StateError('the store cannot read $page: $other'),
  };
  final notRead = c.read(storePageNotReadProvider);
  final loading = notRead != null && notRead.pagePublicId == page;
  if ((content.content is ContentNotRead) != loading) {
    throw StateError('page $page is '
        '${content.content is ContentNotRead ? 'not read' : 'read'} in the '
        'store, and the loading face is ${loading ? 'up' : 'down'}');
  }
  final stored = {
    for (final row in content.elements)
      if (row case LiveElement(:final payload)
          when payload.kind == ElementKind.agent)
        row.publicId: switch (payload.data['position']) {
          final JsonObject at => Offset(
              (at['dx']! as num).toDouble(),
              (at['dy']! as num).toDouble(),
            ),
          _ => null,
        },
  };
  final drawn = {
    for (final agent in c.read(agentProvider)) agent.id: agent.position,
  };
  final apart = [
    for (final id in {...stored.keys, ...drawn.keys})
      if (stored[id] == null ||
          drawn[id] == null ||
          (stored[id]! - drawn[id]!).distance >= 0.5)
        '$id: store ${stored[id]}, canvas ${drawn[id]}',
  ];
  if (!loading && apart.isNotEmpty) {
    throw StateError(
        'the canvas is not the store\'s page: ${apart.join('; ')}');
  }
  final unstacked = [
    if (!loading)
      for (final (kind, drawnOrder, stacked) in _stackings(c, content))
        if (!listEquals(
          [
            for (final id in drawnOrder)
              if (stacked.contains(id)) id
          ],
          [
            for (final id in stacked)
              if (drawnOrder.contains(id)) id
          ],
        ))
          'the canvas stacks the $kind $drawnOrder, the store stacks them '
              '$stacked',
  ];
  if (unstacked.isNotEmpty) throw StateError(unstacked.join('; '));
  if (loading && drawn.isNotEmpty) {
    throw StateError('page $page is loading, and the canvas draws $drawn');
  }
  return 'CLOUDSTORE page $page of $open '
      '${loading ? 'is loading, ${notRead.needsConnection ? 'needing a connection, ' : ''}with nothing drawn' : 'draws the store\'s ${stored.length} agents'}';
}

List<(String, List<String>, List<String>)> _stackings(
  ProviderContainer c,
  PageContent content,
) {
  List<String> stackedOf(ElementKind kind) => [
        for (final row in [
          for (final row in content.elements)
            if (row case LiveElement(:final payload, :final sortIndex)
                when payload.kind == kind)
              (id: row.publicId, sortIndex: sortIndex),
        ]..sortBySortIndex((row) => row.sortIndex))
          row.id,
      ];
  final groups = [
    for (final row in content.lineupGroups)
      if (row case LiveLineupGroup(:final payload, :final sortIndex))
        (
          row:
              CloudLineupRow(publicId: row.publicId, payload: payload.toJson()),
          sortIndex: sortIndex
        ),
  ]..sortBySortIndex((group) => group.sortIndex);
  final stored =
      lineUpGraphFromCloudRows([for (final group in groups) group.row]).graph;
  final lineups = c.read(lineUpProvider);
  return [
    (
      'agents',
      [for (final agent in c.read(agentProvider)) agent.id],
      stackedOf(ElementKind.agent),
    ),
    (
      'abilities',
      [for (final ability in c.read(abilityProvider)) ability.id],
      stackedOf(ElementKind.ability),
    ),
    (
      'drawings',
      [for (final drawing in c.read(drawingProvider).elements) drawing.id],
      stackedOf(ElementKind.drawing),
    ),
    (
      'texts',
      [for (final text in c.read(textProvider)) text.id],
      stackedOf(ElementKind.text),
    ),
    (
      'images',
      [for (final image in c.read(placedImageProvider).images) image.id],
      stackedOf(ElementKind.image),
    ),
    (
      'utilities',
      [for (final utility in c.read(utilityProvider)) utility.id],
      stackedOf(ElementKind.utility),
    ),
    (
      'lineup origins',
      [for (final origin in lineups.origins) origin.id],
      [for (final origin in stored.origins) origin.id],
    ),
    (
      'lineup landings',
      [for (final landing in lineups.landings) landing.id],
      [for (final landing in stored.landings) landing.id],
    ),
    (
      'lineups',
      [for (final link in lineups.links) link.id],
      [for (final link in stored.links) link.id],
    ),
  ];
}

String expectStoreEditable(ProviderContainer c) {
  final open = c.read(strategyProvider).strategyId;
  final owner = c.read(storeOwnedProvider)?.strategyId;
  final facts = c.read(strategySaveStateProvider).storeOwned;
  final can = c.read(currentStrategyCapabilitiesProvider);
  final viewOnly = c.read(isViewOnlyStrategyProvider);
  final controls = {
    'add a page': can.canAddPage,
    'rename a page': can.canRenamePage,
    'delete a page': can.canDeletePage,
    'reorder pages': can.canReorderPages,
    'change every page': can.canChangeEveryPage,
    'rename the strategy': can.canRenameStrategy,
  };
  if (open == null || owner != open || facts == null) {
    throw StateError('$open is not store-owned with save facts (the store '
        'owns $owner, facts $facts)');
  }
  final missing = [
    for (final MapEntry(:key, :value) in controls.entries)
      if (!value) key,
  ];
  if (!can.canEditPages || viewOnly || missing.isNotEmpty) {
    throw StateError('the store-owned $open '
        '${can.canEditPages ? 'can' : 'cannot'} edit its page, is '
        '${viewOnly ? '' : 'not '}view-only, and cannot $missing');
  }
  return 'CLOUDSTORE $open is store-owned; its page, its pages, every page '
      'at once and its name are editable';
}

String expectStoreViewOnly(ProviderContainer c) {
  final open = c.read(strategyProvider).strategyId;
  final owner = c.read(storeOwnedProvider)?.strategyId;
  final can = c.read(currentStrategyCapabilitiesProvider);
  final viewOnly = c.read(isViewOnlyStrategyProvider);
  if (open == null || owner != open) {
    throw StateError('$open is not store-owned (the store owns $owner)');
  }
  if (can.canEditPages || !viewOnly) {
    throw StateError('the store-owned $open '
        '${can.canEditPages ? 'can' : 'cannot'} edit its page and is '
        '${viewOnly ? '' : 'not '}view-only');
  }
  return 'CLOUDSTORE $open is store-owned, cannot edit its page and is '
      'view-only';
}

List<String> _storeCommitReports(ProviderContainer c) =>
    c.read(storeOwnedProvider.notifier).handoverReports;

Future<String> waitCanvasInStore(ProviderContainer c, Duration within) async {
  final until = DateTime.now().add(within);
  while (true) {
    final save = c.read(strategySaveStateProvider);
    final reports = _storeCommitReports(c);
    if (reports.isNotEmpty) {
      throw StateError('the canvas was not saved by the store: $reports');
    }
    final facts = save.storeOwned;
    if (facts == null) throw StateError('the open strategy is not store-owned');
    if (!facts.canvasAheadOfStore && !save.isDirty) {
      return 'CLOUDSTORE the store holds the canvas; the store is '
          '${facts.storeAheadOfServer.runtimeType}';
    }
    if (DateTime.now().isAfter(until)) {
      throw StateError('the canvas was still ahead of the store after '
          '${within.inSeconds} s');
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

Future<String> expectCanvasHeld(ProviderContainer c, Duration within) async {
  final until = DateTime.now().add(within);
  while (true) {
    final facts = c.read(strategySaveStateProvider).storeOwned;
    final reports = _storeCommitReports(c);
    if (facts != null && facts.canvasAheadOfStore && reports.isNotEmpty) {
      return 'CLOUDSTORE the canvas is held, unsaved: ${reports.last}';
    }
    if (!DateTime.now().isBefore(until)) {
      throw StateError('the canvas is not held: facts $facts, reports '
          '$reports');
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

final _serverAsRemembered = <String, String>{};

String expectOpenPath(ProviderContainer c, String path) {
  if (path != 'old' && path != 'store') {
    throw ArgumentError.value(path, 'expectOpenPath', 'old or store');
  }
  final open = c.read(strategyProvider).strategyId;
  if (open == null) throw StateError('no strategy is open');
  final owned = c.read(storeOwnedProvider)?.strategyId == open;
  final oldWork = c
      .read(strategyOpQueueProvider.notifier)
      .holdsWorkFor(open, accountId: c.read(authProvider).user?.id);
  final shown = owned ? 'store' : 'old';
  if (shown != path) {
    throw StateError('$open opened on the $shown path, not the $path path; '
        'the old outbox holds work for it: $oldWork');
  }
  return 'OPENPATH $open opened on the $path path; the old outbox holds work '
      'for it: $oldWork';
}

Future<String> waitOldWorkMoved(ProviderContainer c, int seconds) async {
  final open = c.read(strategyProvider).strategyId;
  if (open == null) throw StateError('no strategy is open');
  final accountId = c.read(authProvider).user?.id;
  final queue = c.read(strategyOpQueueProvider.notifier);
  final until = DateTime.now().add(Duration(seconds: seconds));
  while (queue.holdsWorkFor(open, accountId: accountId)) {
    if (DateTime.now().isAfter(until)) {
      throw StateError('the old outbox still holds work for $open after '
          '$seconds s: it was not moved into the store\'s queue');
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  final ofOpen = '${Uri.encodeComponent(accountId ?? '')}|'
      '${Uri.encodeComponent(open)}|';
  final left = [
    for (final issue in c.read(strategyOpQueueProvider).loadIssues)
      if (issue.storageKey.startsWith(ofOpen)) issue,
  ];
  if (left.isNotEmpty) {
    throw StateError('old outbox work stays there: '
        '${[for (final issue in left) issue.error]}');
  }
  return 'OLDOUTBOX holds nothing for $open: its work moved into the store';
}

String expectOldOutboxEmpty(ProviderContainer c) {
  final queue = c.read(strategyOpQueueProvider);
  final work = queue.accountOutbox.workCount;
  if (work != 0 || queue.loadIssues.isNotEmpty) {
    throw StateError('the old outbox holds $work record(s) and '
        '${queue.loadIssues.length} it cannot read or move');
  }
  return 'OLDOUTBOX holds nothing for the signed-in account';
}

String expectOldQueueEmpty(ProviderContainer c) {
  final open = c.read(strategyProvider).strategyId;
  if (open == null) throw StateError('no strategy is open');
  final holds = c
      .read(strategyOpQueueProvider.notifier)
      .holdsWorkFor(open, accountId: c.read(authProvider).user?.id);
  if (holds) {
    throw StateError('the old outbox holds work for $open');
  }
  return 'CLOUDSTORE nothing in the old queue for $open';
}

Map<String, Offset> placedPositions(ProviderContainer c) => {
      for (final agent in c.read(agentProvider)) agent.id: agent.position,
      for (final origin in c.read(lineUpProvider).origins)
        origin.id: origin.agent.position,
    };

Future<String> expectChipTellsServer(
  ProviderContainer c,
  String? tooltip,
  List<LaggingRow> lagging,
) async {
  final owner = c.read(storeOwnedProvider);
  final open = c.read(strategyProvider).strategyId;
  if (owner == null || owner.strategyId != open) {
    throw StateError('$open is not store-owned');
  }
  final face = c.read(storeSyncFaceProvider);
  final repository = c.read(convexStrategyRepositoryProvider);
  final verdict = await _againstServer(
    owner.store,
    open!,
    owner.reader,
    (
      pageList: (strategyId) => repository.readPageListAs(
            strategyId,
            accountSubject: owner.reader.subject,
          ),
      page: (strategyId, pageId) => repository.readPageAs(
            strategyPublicId: strategyId,
            pagePublicId: pageId,
            accountSubject: owner.reader.subject,
          ),
    ),
  );
  final server = switch (verdict) {
    Compared(:final differences, :final unjudged) => switch ([
        for (final difference in differences ?? const <String>[])
          if (excusedBy(difference, lagging) == null) difference,
        ...unjudged,
      ]) {
        [] when differences != null => null,
        final unexcused => 'differs: ${unexcused.join('; ')}',
      },
    NotCompared(:final why) => 'not compared: $why',
  };
  final l10n = c.read(l10nProvider);
  final viewOnly = l10n.syncButtonViewOnlyTooltip('');
  final shown = switch (tooltip) {
    final shown? when shown.startsWith(viewOnly) =>
      shown.substring(viewOnly.length),
    final shown => shown,
  };
  final [syncedBefore, syncedAfter] =
      l10n.syncButtonSyncedAtTooltip('\u0000').split('\u0000');
  final saysSynced = shown == l10n.syncButtonSyncedTooltip ||
      (shown != null &&
          shown.length > syncedBefore.length + syncedAfter.length &&
          shown.startsWith(syncedBefore) &&
          shown.endsWith(syncedAfter));
  final words = 'CHIP "${tooltip ?? 'no sync chip'}" as $face; the server '
      '${server ?? 'holds what the store shows'}';
  if ((face is AllOnServer || saysSynced) && server != null) {
    throw StateError('the chip says synced and $words');
  }
  return words;
}

String? stackingDifference({
  required List<({String id, String kind})> canvas,
  required List<({String id, String kind, int sortIndex})> server,
}) {
  final placeOf = {for (final row in server) row.id: row.sortIndex};
  final shownIds = {for (final item in canvas) item.id};
  final unshown = [
    for (final row in server)
      if (!shownIds.contains(row.id)) row.id
  ];
  final unsent = [
    for (final item in canvas)
      if (!placeOf.containsKey(item.id)) item.id
  ];
  if (unshown.isNotEmpty || unsent.isNotEmpty) {
    return 'not on the canvas $unshown, not on the server $unsent';
  }
  final kindOf = {for (final row in server) row.id: row.kind};
  final otherKind = [
    for (final item in canvas)
      if (kindOf[item.id] != item.kind)
        '${item.id} is ${item.kind} on the canvas, ${kindOf[item.id]} on the '
            'server',
  ];
  if (otherKind.isNotEmpty) return otherKind.join('; ');
  final drawn = [...server]..sortBySortIndex((row) => row.sortIndex);
  final kinds = {for (final item in canvas) item.kind};
  for (final kind in kinds) {
    final shown = [
      for (final item in canvas)
        if (item.kind == kind) item.id
    ];
    final ofKind = shown.toSet();
    final stacked = [
      for (final row in drawn)
        if (ofKind.contains(row.id)) row.id
    ];
    if (!listEquals(shown, stacked)) {
      return '$kind ${[for (final id in shown) '$id:${placeOf[id]}']}';
    }
  }
  return null;
}

Future<String> expectServerUnchanged(ProviderContainer c, String name) async {
  final open = c.read(strategyProvider).strategyId;
  if (open == null) throw StateError('no strategy is open');
  final subscriptions = c.read(editorSubscriptionsProvider);
  final shell = await subscriptions.readShell(open);
  final pages = [...shell.pages]
    ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
  final lines = [
    'strategy ${shell.header.name} r${shell.header.revision} '
        '${shell.header.mapData}',
    for (final page in pages) ...[
      'page ${page.publicId} "${page.name}" at ${page.sortIndex} '
          '${page.isAttack ? 'attack' : 'defend'} r${page.revision}',
      ...switch (await subscriptions.readPage(
        strategyPublicId: open,
        pagePublicId: page.publicId,
      )) {
        final read => [
            '  content r${read.content.revision} '
                'settings ${jsonEncode(read.content.settings)}',
            for (final element in read.elements)
              '  ${element.publicId} r${element.revision}'
                  '${element.deleted ? ' deleted' : ''} '
                  '${jsonEncode(element.payload)}',
            for (final lineup in read.lineups)
              '  lineup ${lineup.publicId} r${lineup.revision}'
                  '${lineup.deleted ? ' deleted' : ''}',
          ],
      },
    ],
  ];
  final server = lines.join('; ');
  final remembered = _serverAsRemembered[name];
  if (remembered == null) {
    _serverAsRemembered[name] = server;
    return 'CLOUDSTORE the server holds $server';
  }
  if (remembered != server) {
    throw StateError(
        'the server changed since "$name": was $remembered, is $server');
  }
  return 'CLOUDSTORE the server is as it was at "$name": $server';
}
