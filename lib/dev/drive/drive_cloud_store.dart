import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/painting.dart' show Offset;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/canonical_json.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/collab/cloud_results.dart';
import 'package:icarus/collab/collab_models.dart'
    show AppliedOpAck, ElementDeleteOp, RemotePageSnapshot;
import 'package:icarus/collab/convex_client.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/page_copy_id.dart';
import 'package:icarus/const/sort_index_order.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/library_rows/page_items.dart';
import 'package:icarus/library_store/call_governor.dart' show WordFrom;
import 'package:icarus/library_store/cloud_sender.dart';
import 'package:icarus/library_store/cloud_sender_provider.dart';
import 'package:icarus/library_store/held_reads.dart'
    show RefusedResults, SenderStepThrows;
import 'package:icarus/library_store/landed_retiring.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/library_store_sqlite.dart';
import 'package:icarus/library_store/server_rows.dart';
import 'package:icarus/library_store/stall_exits.dart';
import 'package:icarus/library_store/sender_store.dart';
import 'package:icarus/library_store/slowed_engine.dart';
import 'package:icarus/library_store/storage_failure_words.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/providers/collab/active_page_live_sync_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart';
import 'package:icarus/providers/collab/drawn_cloud_pages_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/editor_subscriptions_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/in_app_debug_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/strategy_image_source.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/text_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/strategy/canvas_shows.dart';
import 'package:icarus/strategy/cloud_page_rows.dart'
    show collectLocalElementEnvelopes;
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/store_sync_face.dart';
import 'package:icarus/strategy/strategy_import_export.dart'
    show cloudStrategyExporterProvider;
import 'package:icarus/strategy/strategy_page_source.dart'
    show storeOwnedProvider;
import 'package:icarus_library/icarus_library.dart' hide ElementDeleteOp;
import 'package:icarus_library/icarus_library.dart' as queue
    show ElementDeleteOp;
import 'package:uuid/uuid.dart';

CloudSender? _sending(ProviderContainer c) =>
    c.exists(cloudSenderProvider) ? c.read(cloudSenderProvider) : null;

CloudSender _sender(ProviderContainer c) =>
    _sending(c) ??
    (throw StateError('the cloud store does not send in this run'));

LibraryStore _storeOf(ProviderContainer c) => _sender(c).store.store;

String _senderWords(ProviderContainer c) => _viewWords(_sender(c).view);

String _viewWords(SenderView view) => [
      view.run,
      for (final MapEntry(:key, :value) in view.strategies.entries)
        '$key: $value',
    ].join('; ');

bool _nothingToSend(
  ProviderContainer c,
  CloudSender sender,
  SenderView view,
) =>
    switch (c.read(libraryStoreProvider)) {
      LibraryStoreReady(:final store) => !identical(store, sender.store.store),
      _ => true,
    } &&
    (c.read(authProvider).user?.id ?? '').isEmpty &&
    view.strategies.isEmpty;

const _nothingToSendWords = ' (the store it served is no longer open, nobody '
    'was signed in and it had served no strategy)';

Account _signedIn(ProviderContainer c) =>
    switch (c.read(authProvider).user?.id) {
      final String id when id.isNotEmpty => Account(id),
      _ => throw StateError('nobody is signed in'),
    };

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
  final queue = c.read(strategyOpQueueProvider);
  final holds = c
      .read(strategyOpQueueProvider.notifier)
      .holdsWorkFor(open, accountId: c.read(authProvider).user?.id);
  final refused = [
    for (final entry in c.read(inAppDebugProvider))
      if (entry.source == 'strategy_op_queue:store_owned') entry.message,
  ];
  if (holds || queue.pending.isNotEmpty || refused.isNotEmpty) {
    throw StateError('the old queue was written for $open: holds work $holds, '
        '${queue.pending.length} pending, refused writes $refused');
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

Future<String> expectServerStacksAsCanvas(
  ProviderContainer c, {
  String? onTop,
}) async {
  final open = c.read(strategyProvider).strategyId;
  final pageId = c.read(strategyPageSessionProvider).activePageId;
  if (open == null || pageId == null) throw StateError('no page is open');
  final canvas = switch (readCanvas(c.read(_containerRef), open, pageId)) {
    final CanvasOf shown => shown,
    CanvasNotShown() => throw StateError('the canvas does not show $pageId'),
  };
  final read = await c.read(editorSubscriptionsProvider).readPage(
        strategyPublicId: open,
        pagePublicId: pageId,
      );
  final shown = [
    for (final envelope in collectLocalElementEnvelopes(canvas))
      (id: envelope.publicId, kind: envelope.kind.name),
  ];
  if (onTop != null) {
    final kind = shown.where((item) => item.id == onTop).firstOrNull?.kind;
    final top = shown.lastWhere((item) => item.kind == kind,
        orElse: () => (id: '', kind: ''));
    if (top.id != onTop) {
      throw StateError('$onTop is not on top of its kind on the canvas: '
          '${[for (final item in shown) item.id]}');
    }
  }
  final difference = stackingDifference(
    canvas: shown,
    server: [
      for (final element in read.elements)
        if (!element.deleted)
          (
            id: element.publicId,
            kind: element.elementType,
            sortIndex: element.sortIndex,
          ),
    ],
  );
  if (difference != null) {
    throw StateError('the server stacks page $pageId differently: $difference');
  }
  return 'STACKING the server stacks page $pageId as the canvas does';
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
      throw StateError('storeExpect takes true (the open strategy) or "held"');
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

Future<String> waitStoreRefusedLate(
    ProviderContainer c, Duration within) async {
  final store = _storeOf(c);
  final until = DateTime.now().add(within);
  while (true) {
    for (final (strategyId, cloud) in await _cloudQueues(store)) {
      for (final attempt in cloud.queue.attempts.values) {
        if (attempt.outcome
            case AttemptRefusedWhole(refusal: BatchRefusal.uncheckedTooLate)) {
          return 'CLOUDSTORE attempt ${attempt.number} of $strategyId was '
              'refused as arriving too late for its basis: '
              '${attempt.opIds.join(', ')}';
        }
      }
    }
    if (DateTime.now().isAfter(until)) {
      throw StateError(
        'no attempt was refused as late within ${within.inSeconds} s; sender '
        '${_senderWords(c)}',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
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

Future<List<(String, CloudStrategy)>> _cloudQueues(LibraryStore store) async =>
    (await _cloudQueuesAndRefusals(store)).queues;

Future<({List<(String, CloudStrategy)> queues, List<String> refused})>
    _cloudQueuesAndRefusals(LibraryStore store) async {
  final queues = <(String, CloudStrategy)>[];
  for (final strategyId in _storedCloudStrategies(store)) {
    if (store.refusedStrategies.containsKey(strategyId)) continue;
    switch (await store.readStrategy(strategyId)) {
      case Found(value: StrategyContent(sync: final CloudStrategy cloud)):
        queues.add((strategyId, cloud));
      case InUnreadableStrategy(
          listing: UnreadableStrategyListing(refused: StoredRowsDisagree()),
        ):
        break;
      case final other:
        throw StateError('the queue of $strategyId could not be read: $other');
    }
  }
  final refused = store.refusedStrategies;
  return (
    queues: [
      for (final queue in queues)
        if (!refused.containsKey(queue.$1)) queue,
    ],
    refused: [
      for (final MapEntry(key: strategyId, value: refusal) in refused.entries)
        '$strategyId is refused by the store, so its work is not sent: '
            '${refusal.reason}',
    ],
  );
}

int _onRecordForUndo(CloudStrategy cloud) =>
    cloud.queue.landed.length - Retiring.waitingForAResult(cloud).length;

Future<String> waitStoreSent(
  ProviderContainer c,
  Duration within, {
  bool landedMayWait = false,
}) =>
    waitStoreSentIn(
      _storeOf(c),
      within,
      landedMayWait: landedMayWait,
      senderWords: () => _senderWords(c),
    );

Future<String> waitStoreSentIn(
  LibraryStore store,
  Duration within, {
  bool landedMayWait = false,
  required String Function() senderWords,
}) async {
  final until = DateTime.now().add(within);
  while (true) {
    final (:queues, :refused) = await _cloudQueuesAndRefusals(store);
    if (refused.isNotEmpty) throw StateError(refused.join('; '));
    if (queues.isEmpty) {
      throw StateError('the store lists no cloud queue to wait on');
    }
    final left = [
      for (final (strategyId, cloud) in queues)
        if (cloud.queue.entries.isNotEmpty ||
            (!landedMayWait && Retiring.waitingForAResult(cloud).isNotEmpty))
          '$strategyId: ${cloud.queue.entries.length} entries, '
              '${Retiring.waitingForAResult(cloud).length} landed',
    ];
    if (left.isEmpty) {
      final landed = [
        for (final (strategyId, cloud) in queues)
          if (Retiring.waitingForAResult(cloud).isNotEmpty)
            '${Retiring.waitingForAResult(cloud).length} landed ops of '
                '$strategyId',
      ];
      final onRecord = [
        for (final (strategyId, cloud) in queues)
          if (_onRecordForUndo(cloud) > 0)
            '${_onRecordForUndo(cloud)} deletes of $strategyId',
      ];
      return 'CLOUDSTORE every queue is empty and '
          '${landed.isEmpty ? 'no landed work waits for a result' : '${landed.join(', ')} wait for a result'}'
          '${onRecord.isEmpty ? '' : '; ${onRecord.join(', ')} kept on record for an undo'}'
          '; sender ${senderWords()}';
    }
    if (DateTime.now().isAfter(until)) {
      throw StateError(
        'work left after ${within.inSeconds} s: ${left.join('; ')}; sender '
        '${senderWords()}',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
}

Future<List<String>> storeQueueRecords(ProviderContainer c) async => [
      for (final (strategyId, cloud) in await _cloudQueues(_storeOf(c)))
        'CLOUDSTORE record of $strategyId: written in strategy life '
            '${cloud.queue.shown.strategy?.life}; queued '
            '[${[
          for (final entry in cloud.queue.entries)
            if (entry is PendingOp)
              '${entry.id} ${entry.op.type.wireName} life '
                  '${expectedLifeOf(entry)} strategy life ${entry.strategyLife} '
                  '${cloud.views[entry.id]?.state}',
        ].join('; ')}]; set aside ${switch (cloud.queue.strategy.setAside) {
          SetAside(:final generations) => [
              for (final generation in generations)
                '$generation: '
                    '${generation.entries.map((entry) => entry.id).join(', ')}',
            ].join('; '),
          NothingSetAside() => 'nothing',
        }}; tally ${Tally.of(cloud.queue, DateTime.now()).toJson()}',
    ];

Future<List<String>> storeNeedsYou(ProviderContainer c) async {
  final lines = <String>[];
  for (final (strategyId, cloud) in await _cloudQueues(_storeOf(c))) {
    for (final entry in cloud.queue.entries) {
      if (cloud.views[entry.id]?.state case NeedsUser(:final reason)) {
        lines.add(
          'CLOUDSTORE needs you: ${entry.id} of $strategyId, ${reason.runtimeType} '
          '$reason',
        );
      }
    }
  }
  if (lines.isEmpty) throw StateError('no entry needs the user');
  return lines;
}

Future<String> storeUseCloud(ProviderContainer c, String itemId) async {
  final store = _storeOf(c);
  final strategyId = await _strategyHolding(store, itemId);
  final chosen = await useCloudAs(store, _signedIn(c), strategyId);
  return 'CLOUDSTORE used the cloud\'s version for ${chosen.join(', ')} of '
      '$strategyId';
}

Future<String> _strategyHolding(LibraryStore store, String itemId) async {
  for (final strategyId in _storedCloudStrategies(store)) {
    final read = await store.readStrategy(strategyId);
    if (read is! Found<StrategyContent>) continue;
    for (final page in read.value.pages) {
      final content = await store.readPage(strategyId, page.publicId);
      if (content is! Found<PageContent>) continue;
      if (content.value.elements.any((element) => element.publicId == itemId)) {
        return strategyId;
      }
    }
  }
  throw StateError('the store holds no item $itemId');
}

Future<List<String>> useCloudAs(
  LibraryStore store,
  Account signedIn,
  String strategyId,
) async {
  final CloudStrategy cloud;
  switch (await store.readStrategy(strategyId)) {
    case Found(value: StrategyContent(sync: final CloudStrategy found)):
      cloud = found;
    case final other:
      throw StateError('the queue of $strategyId could not be read: $other');
  }
  final chosen = [
    for (final entry in cloud.queue.entries)
      if (cloud.views[entry.id]?.state is NeedsUser) entry.id,
  ];
  if (chosen.isEmpty)
    throw StateError('no entry of $strategyId needs the user');
  for (final opId in chosen) {
    switch (await store.record(signedIn, strategyId, [UserUsedCloud(opId)])) {
      case Saved(:final value):
        for (final outcome in value.outcomes) {
          if (outcome case ReportNotApplicable(:final why)) {
            throw StateError('use cloud for $opId was not applied: $why');
          }
        }
      case NothingToSave():
        throw StateError('use cloud for $opId changed nothing');
      case Refused(:final reason):
        throw StateError('use cloud for $opId was refused: $reason');
      case NotSaved(:final failure):
        throw StateError(
          'use cloud for $opId was not written: '
          '${storageFailureWords(failure, StoreStep.refusedSave)}',
        );
      case SaveInDoubt(:final failure):
        throw StateError(
          'use cloud for $opId may not have been written: '
          '${storageFailureWords(failure, StoreStep.saveInDoubt)}',
        );
    }
  }
  return chosen;
}

Future<String> waitStoreHeld(
  ProviderContainer c,
  Duration within, {
  bool bySender = false,
}) async {
  final strategyId = storedCloudStrategy(c);
  final until = DateTime.now().add(within);
  while (true) {
    final cloud = switch (await _storeOf(c).readStrategy(strategyId)) {
      Found(value: StrategyContent(sync: final CloudStrategy cloud)) => cloud,
      final other => throw StateError('$strategyId could not be read: $other'),
    };
    final sender = _sender(c);
    final viewer = sender.readWord(strategyId);
    if (standingOf(cloud.queue) == Standing.editAccessLost &&
        sender.callOf(strategyId) is NothingOut &&
        cloud.queue.entries.isNotEmpty &&
        viewer != null &&
        viewer.cannot == null &&
        (!bySender ||
            (viewer.from == WordFrom.accessCheck &&
                viewer.connection == sender.inputs.connection))) {
      return 'CLOUDSTORE $strategyId is held for lost edit access with '
          '${cloud.queue.entries.length} entries unsent, and its page list '
          'said this account can only view it'
          '${bySender ? ' (the sender\'s own read on connection ${viewer.connection}, check ${sender.accessChecks(strategyId)?.count})' : ''}';
    }
    if (DateTime.now().isAfter(until)) {
      throw StateError(
        '$strategyId was not held for lost edit access with a viewer\'s '
        '${bySender ? 'answer from the sender\'s own read ' : 'answer '}within ${within.inSeconds} s: standing '
        '${standingOf(cloud.queue).name}, ${cloud.queue.entries.length} '
        'entries, viewer answer $viewer; sender ${_senderWords(c)}',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
}

Future<String> waitStoreReading(ProviderContainer c, Duration within) async {
  final sender = _sender(c);
  final before = sender.reads;
  final until = DateTime.now().add(within);
  while (true) {
    if (sender.reads > before) {
      if (sender.reading(storedCloudStrategy(c)) case final why?) {
        return 'CLOUDSTORE the sender had a read in flight when this step '
            'looked: $why; it may be answered or lost before the network '
            'returns; sender ${_senderWords(c)}';
      }
    }
    if (DateTime.now().isAfter(until)) {
      throw StateError(
        'the sender had no read in flight that it began within '
        '${within.inSeconds} s; ${sender.reads - before} began and ended; '
        'sender ${_senderWords(c)}',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<String> waitStoreSending(ProviderContainer c, Duration within) async {
  final sender = _sender(c);
  final until = DateTime.now().add(within);
  while (true) {
    if (sender.callOf(storedCloudStrategy(c))
        case SendOut(:final batch, :final session)) {
      return 'CLOUDSTORE the sender had a send in flight when this step '
          'looked: ${batch.ops.length} ops in session $session; sender '
          '${_senderWords(c)}';
    }
    if (DateTime.now().isAfter(until)) {
      throw StateError(
        'the sender had no send in flight within ${within.inSeconds} s; '
        'sender ${_senderWords(c)}',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

List<String> storeSessionOpenings(
  ProviderContainer c, {
  required bool stampExpected,
}) =>
    [
      reconnectSessionOpening(
        _sender(c).store.reports,
        storedCloudStrategy(c),
        stampExpected: stampExpected,
      ),
    ];

({int cut, int session}) _cutIn(List<SenderReport> reports, String strategyId) {
  final binds = [
    for (final (index, report) in reports.indexed)
      if (report
          case SessionOpenedFor(
            strategyId: final id,
            :final session,
            :final stamp,
          ) when id == strategyId)
        (index: index, session: session, connection: stamp.connection),
  ];
  final connections = {for (final bind in binds) bind.connection};
  if (binds.isEmpty || connections.length != 2) {
    throw StateError(
      'the sender bound $strategyId on ${connections.length} connections, '
      'not two, so the cut cannot be told apart',
    );
  }
  final first = binds.first.connection;
  final at = binds.indexWhere((bind) => bind.connection != first);
  return (cut: binds[at - 1].index, session: binds[at].session);
}

String reconnectSessionOpening(
  List<SenderReport> reports,
  String strategyId, {
  required bool stampExpected,
}) {
  final (:cut, :session) = _cutIn(reports, strategyId);
  final opened = [
    for (final report in reports.sublist(cut + 1))
      if (report
          case EventsWritten(
            strategyId: final id,
            :final events,
            :final effects
          ) when id == strategyId)
        for (final opening in effects.whereType<SessionOpened>())
          (session: opening.session, by: _openedBy(events)),
  ];
  String words(({int session, String? by}) opening) =>
      'session ${opening.session} by ${opening.by ?? 'a result\'s stamp'}';
  if (opened case [final only] when only.session == session) {
    if (stampExpected && only.by != null) {
      throw StateError(
        'the reconnect after the cut bound $strategyId to ${words(only)}, '
        'not by a result\'s stamp',
      );
    }
    return 'CLOUDSTORE the reconnect after the cut bound $strategyId to '
        '${words(only)}, the one session opened from the cut to the end of '
        'the run';
  }
  throw StateError(
    'the reconnect after the cut bound session $session of $strategyId, and '
    'from the cut to the end of the run the store opened '
    '${opened.isEmpty ? 'no session' : opened.map(words).join(', ')}, not '
    'that session alone',
  );
}

String storeResultsDropped(ProviderContainer c) {
  final strategyId = storedCloudStrategy(c);
  final dropped = [
    for (final report in _sender(c).store.reports)
      if (report case StoredResultsDroppedReport(:final dropped)
          when report.strategyId == strategyId)
        dropped,
  ];
  if (dropped case [final only]) {
    return 'CLOUDSTORE the sender reported once that the stored results of '
        '$strategyId were dropped: ${only.group}: ${only.problem}';
  }
  throw StateError(
    'the sender reported ${dropped.length} drops of the stored results of '
    '$strategyId, not one',
  );
}

List<String> storeAnswerLostAndResent(ProviderContainer c) => [
      lostAnswerResent(_sender(c).store.reports, storedCloudStrategy(c)),
    ];

String storeResentAsApplied(ProviderContainer c) {
  final strategyId = storedCloudStrategy(c);
  final answers = [
    for (final report in _sender(c).store.reports)
      if (report case EventsWritten(strategyId: final id) when id == strategyId)
        for (final event in report.events)
          if (event case OpAnswered(:final attempt, :final answer)
              when report.effects
                  .contains(AnswerAdmitted(attempt, opId: answer.opId)))
            (attempt: attempt, answer: answer),
  ];
  for (final (:attempt, :answer) in answers) {
    if (answer case NoopAnswer(replay: NoopReplay.appliedWhenFirstReceived)) {
      return 'CLOUDSTORE ${answer.opId} was sent again in attempt $attempt, '
          'and the server answered it as applied when first received';
    }
  }
  throw StateError(
    'did not reach the case: no op this page sent was answered as applied '
    'when first received; answers admitted: '
    '${answers.isEmpty ? 'none' : answers.map((a) => '${a.answer.opId} '
        '${_answerWords(a.answer)} in attempt ${a.attempt}').join(', ')}',
  );
}

String _answerWords(OpAnswer answer) => switch (answer) {
      AppliedAnswer(:final revision) => 'applied at revision $revision',
      NoopAnswer(:final replay) => 'changed nothing (${replay.name})',
      NoopWithoutRevision() => 'changed nothing, with no revision',
      RejectedAnswer(:final reason) => 'rejected (${reason.name})',
      FailedAnswer(:final message) => 'failed ($message)',
      AnswerWithoutLife(replay: NoopReplay.appliedWhenFirstReceived) =>
        'applied when first received, answered with no life',
      AnswerWithoutLife() => 'answered with no life',
    };

sealed class _Resend {
  const _Resend(this.words);

  final String words;
}

final class _AnsweredAsApplied extends _Resend {
  const _AnsweredAsApplied(super.words);
}

final class _NeverReceived extends _Resend {
  const _NeverReceived(super.words);
}

final class _ResendWrong extends _Resend {
  const _ResendWrong(super.words);
}

String lostAnswerResent(List<SenderReport> reports, String strategyId) {
  final sent = <int, ClaimedBatch>{
    for (final report in reports)
      if (report case BatchSentAs(strategyId: final id, :final batch)
          when id == strategyId)
        batch.attempt: batch,
  };
  final writes = [
    for (final report in reports)
      if (report case EventsWritten(strategyId: final id) when id == strategyId)
        report,
  ];
  final (:cut, session: _) = _cutIn(reports, strategyId);
  final lost = <int, String>{};
  for (final write in [
    for (final report in reports.sublist(cut + 1))
      if (report case EventsWritten(strategyId: final id) when id == strategyId)
        report,
  ]) {
    final admitted = {
      for (final effect in write.effects)
        if (effect case AnswerAdmitted(:final attempt)) attempt,
    };
    for (final event in write.events) {
      switch (event) {
        case TransportFailed(:final attempt, :final failure)
            when sent.containsKey(attempt):
          lost[attempt] ??= 'no answer came (${failure.name})';
        case OpAnswered(:final attempt, :final point) ||
                BatchRefused(:final attempt, :final point) ||
                BatchAccountMismatch(:final attempt, :final point)
            when sent.containsKey(attempt) && !admitted.contains(attempt):
          lost[attempt] ??= 'its answer came on connection '
              '${point.connection}, which had ended';
        case _:
          break;
      }
    }
  }
  if (lost.isEmpty) {
    throw StateError(
      'did not reach the case: none of the ${sent.length} batches sent for '
      '$strategyId had its answer closed as lost after the cut',
    );
  }
  OpAnswer? admittedAnswer(int attempt, String opId) {
    for (final write in writes) {
      if (!write.effects.contains(AnswerAdmitted(attempt, opId: opId))) {
        continue;
      }
      for (final event in write.events) {
        if (event case OpAnswered(attempt: final at, :final answer)
            when at == attempt && answer.opId == opId) {
          return answer;
        }
      }
    }
    return null;
  }

  final resends = <_Resend>[];
  for (final MapEntry(key: attempt, value: how) in lost.entries) {
    final ops = {for (final op in sent[attempt]!.ops) op.opId};
    final again = [
      for (final later in sent.values)
        if (later.attempt > attempt)
          for (final op in later.ops)
            if (ops.contains(op.opId)) (attempt: later.attempt, opId: op.opId),
    ];
    if (again.isEmpty) {
      resends.add(
        _ResendWrong(
          'attempt $attempt was closed as lost ($how), and none of its ops '
          'was sent again',
        ),
      );
    }
    for (final (attempt: resent, :opId) in again) {
      final first = 'attempt $attempt was closed as lost ($how); $opId was '
          'sent again in attempt $resent';
      resends.add(switch (admittedAnswer(resent, opId)) {
        NoopAnswer(replay: NoopReplay.appliedWhenFirstReceived) =>
          _AnsweredAsApplied(
            '$first, and the server answered it as applied when first '
            'received',
          ),
        AppliedAnswer() => _NeverReceived(
            '$first, and that send applied it: the server never received '
            'attempt $attempt',
          ),
        null => _ResendWrong('$first, and no answer to it was admitted'),
        final other => _ResendWrong(
            '$first, and the server answered ${other.runtimeType}',
          ),
      });
    }
  }
  if (resends.whereType<_AnsweredAsApplied>().firstOrNull case final done?) {
    return 'CLOUDSTORE ${done.words}';
  }
  final words = resends.map((resend) => resend.words).join('; ');
  if (resends.every((resend) => resend is _NeverReceived)) {
    throw StateError('did not reach the case: $words');
  }
  throw StateError(words);
}

String? _openedBy(List<QueueEvent> events) => switch (events
        .where(
          (event) =>
              event is ConnectionReturned ||
              event is AppRestarted ||
              event is AccountChanged,
        )
        .firstOrNull) {
      ConnectionReturned() => 'the reconnect event',
      AppRestarted() => 'the app start',
      AccountChanged() => 'an account change',
      _ => null,
    };

Future<List<String>> storeSyncStates(ProviderContainer c) async {
  final signedIn = switch (c.read(authProvider).user?.id) {
    final String id when id.isNotEmpty => SignedInAs(Account(id)),
    _ => const SignedOut(),
  };
  final library = _storeOf(c).library;
  if (library is! LibraryOpen) throw StateError('the store is shut');
  return [
    for (final summary in library.list.strategies)
      if (summary.sync case KeptInCloud(:final owner, :final tally))
        'CLOUDSTORE sync of ${summary.publicId} for $signedIn: '
            '${syncStateOf(owner, tally, network: Network.online, signedIn: signedIn)}, '
            'the work of $owner; run hold ${_sender(c).runHold ?? 'none'}; '
            'read hold ${_sender(c).cannotRead(summary.publicId) ?? 'none'}; '
            'could not resolve '
            '${_sender(c).couldNotResolve(summary.publicId) ?? 'nothing'}; '
            'inputs ${_sender(c).inputs}; '
            'sender ${_senderWords(c)}',
  ];
}

List<String> _storedCloudStrategies(LibraryStore store) {
  final library = store.library;
  if (library is! LibraryOpen) throw StateError('the store is shut');
  return [
    for (final summary in library.list.strategies)
      if (summary.sync is KeptInCloud || summary.sync is CloudUnverified)
        summary.publicId,
  ];
}

String storedCloudStrategy(ProviderContainer c) {
  final cloud = _storedCloudStrategies(_storeOf(c));
  if (cloud.length != 1) {
    throw StateError('the store holds ${cloud.length} cloud strategies');
  }
  return cloud.single;
}

Future<String> pageListRefusal(
  ProviderContainer c,
  String accountSubject,
) async {
  final strategyId =
      c.read(remoteEditorSnapshotProvider).valueOrNull?.shell.header.publicId;
  if (strategyId == null) throw StateError('no cloud strategy is open');
  final signedIn = c.read(authProvider).user?.id;
  if (signedIn == null || signedIn == accountSubject) {
    throw StateError(
      'a refusal needs a sign-in other than $accountSubject, and this one '
      'is $signedIn',
    );
  }
  try {
    await c
        .read(convexStrategyRepositoryProvider)
        .watchPageList(strategyId, accountSubject: accountSubject)
        .first
        .timeout(const Duration(seconds: 20));
  } catch (error) {
    if (!isAccountMismatchError(error)) rethrow;
    return 'CLOUDSTORE a page list read naming $accountSubject, signed in as '
        '$signedIn, was refused: $error';
  }
  throw StateError(
    'a page list read naming $accountSubject was answered while signed in '
    'as $signedIn',
  );
}

Future<String> batchRefusal(
  ProviderContainer c,
  String accountSubject, {
  required bool readsAccountMismatch,
}) async {
  final strategyId =
      c.read(remoteEditorSnapshotProvider).valueOrNull?.shell.header.publicId;
  if (strategyId == null) throw StateError('no cloud strategy is open');
  final signedIn = c.read(authProvider).user?.id;
  if (signedIn == null || signedIn == accountSubject) {
    throw StateError(
      'a refusal needs a sign-in other than $accountSubject, and this one '
      'is $signedIn',
    );
  }
  final expected = readsAccountMismatch
      ? isAccountMismatchError
      : isTypedConvexForbiddenError;
  try {
    await c
        .read(convexStrategyRepositoryProvider)
        .sendEmptyBatch(
          strategyPublicId: strategyId,
          accountSubject: accountSubject,
          readsAccountMismatch: readsAccountMismatch,
        )
        .timeout(const Duration(seconds: 20));
  } catch (error) {
    if (!expected(error)) rethrow;
    return 'CLOUDSTORE a batch naming $accountSubject, signed in as '
        '$signedIn, ${readsAccountMismatch ? 'reading' : 'not reading'} '
        'the mismatch, was refused: $error';
  }
  throw StateError(
    'a batch naming $accountSubject was answered while signed in as '
    '$signedIn',
  );
}

Future<String> uncheckedDelete(
  ProviderContainer c,
  String elementId, {
  required int basisAgeMs,
  required bool expectRefused,
}) async {
  final page = c.read(remoteEditorSnapshotProvider).valueOrNull?.activePage;
  if (page == null) throw StateError('no cloud page is open');
  final row = page.elements.where((row) => row.publicId == elementId).single;
  final repository = c.read(convexStrategyRepositoryProvider);
  final strategyId = row.strategyPublicId;
  final basis = (await repository.sendWithLiveBasis(
    strategyPublicId: strategyId,
    clientId: 'live-basis',
    ops: const [],
  ))
      .serverTime;
  final delete = ElementDeleteOp(
    opId: 'unchecked-delete-$elementId',
    elementPublicId: elementId,
    pagePublicId: row.pagePublicId,
    expectedElementRevision: row.revision,
    lastWriterWins: true,
  );
  final liveBasis = basis - basisAgeMs;
  final described = 'an unchecked delete of $elementId at revision '
      '${row.revision} with a live basis $basisAgeMs ms before the server '
      'time $basis';
  try {
    final sent = await repository
        .sendWithLiveBasis(
          strategyPublicId: strategyId,
          clientId: 'live-basis',
          ops: [delete],
          liveBasis: liveBasis,
        )
        .timeout(const Duration(seconds: 20));
    final ack = sent.acks.single;
    if (expectRefused || ack is! AppliedOpAck) {
      throw StateError('$described was answered $ack');
    }
    return 'CLOUDSTORE $described was applied at revision '
        '${ack.revision}; server time ${sent.serverTime}';
  } catch (error) {
    if (!expectRefused || !isUncheckedOutsideWindowError(error)) rethrow;
    return 'CLOUDSTORE $described was refused: $error';
  }
}

final class CloudStoreLine {
  const CloudStoreLine(
    this.text, {
    required this.problem,
    this.unjudgedPages = const [],
  });

  final String text;
  final bool problem;
  final List<String> unjudgedPages;
}

final class CloudStoreLog {
  CloudStoreLog({this.finalWait = const Duration(seconds: 30)});

  final Duration finalWait;

  StreamSubscription<SenderView>? _senderViews;
  CloudSender? _watched;
  var stopArmed = false;
  var recoversStops = false;

  bool get _stoppedByTheScript =>
      (stopArmed && SlowedEngine.doubtedACommit) || recoversStops;

  static bool _threwForTheScript(CloudSender sender) => switch (sender.threw) {
        (error: StateError(:final message), stack: _) =>
          message == SenderStepThrows.words,
        _ => false,
      };
  final _senderLines = <CloudStoreLine Function()>[];
  int _senderReportsRead = 0;
  final expected = <ExpectedStrategy>[];
  final lagging = <LaggingRow>[];
  final _comparedBeforeDeleting = <String>{};
  final _heldForLostAccess = <String>{};

  final _leftHeld = <String>{};

  Future<CloudStoreLine> leavesHeld(ProviderContainer c, String itemId) async {
    final strategyId = storedCloudStrategy(c);
    final cloud = switch (await _storeOf(c).readStrategy(strategyId)) {
      Found(value: StrategyContent(sync: final CloudStrategy cloud)) => cloud,
      final other => throw StateError('$strategyId could not be read: $other'),
    };
    final held = [
      for (final entry in cloud.queue.entries)
        if (entry case PendingOp(:final op)
            when op.toJson().values.contains(itemId) &&
                cloud.views[entry.id]?.state is NeedsUser)
          entry.id,
    ];
    if (held.isEmpty) {
      throw StateError('nothing in the queue of $strategyId for $itemId '
          'waits on the player');
    }
    _leftHeld.addAll(held);
    return CloudStoreLine(
      'CLOUDSTORE ${held.join(', ')} for $itemId wait on the player; the run '
      'may end with them held',
      problem: false,
    );
  }

  final _leftUnsent = <String>{};
  final _keptUnsentItems = <String>{};
  bool Function() _stillStopped = () => false;

  Future<CloudStoreLine> sendingStopped(
    ProviderContainer c,
    String itemId,
  ) async {
    final run = c.read(senderRunProvider);
    if (run is! SenderStopped) throw StateError('sending runs: $run');
    final strategyId = storedCloudStrategy(c);
    final cloud = switch (await _storeOf(c).readStrategy(strategyId)) {
      Found(value: StrategyContent(sync: final CloudStrategy cloud)) => cloud,
      final other => throw StateError('$strategyId could not be read: $other'),
    };
    final unsent = [
      for (final entry in cloud.queue.entries)
        if (entry case PendingOp(:final op)
            when op.toJson().values.contains(itemId))
          entry.id,
    ];
    if (unsent.isEmpty) {
      throw StateError('nothing in the queue of $strategyId for $itemId');
    }
    _leftUnsent.addAll(unsent);
    _keptUnsentItems.add(itemId);
    _stillStopped = () => c.read(senderRunProvider) is SenderStopped;
    return CloudStoreLine(
      'CLOUDSTORE sending stopped (${run.threw}); ${unsent.join(', ')} for '
      '$itemId kept in the store unsent; the run may end with them there',
      problem: false,
    );
  }

  Future<CloudStoreLine> heldForLostAccess(
    ProviderContainer c, {
    int? entries,
  }) async {
    final strategyId = storedCloudStrategy(c);
    final cloud = switch (await _storeOf(c).readStrategy(strategyId)) {
      Found(value: StrategyContent(sync: final CloudStrategy cloud)) => cloud,
      final other => throw StateError('$strategyId could not be read: $other'),
    };
    final standing = standingOf(cloud.queue);
    if (standing != Standing.editAccessLost ||
        cloud.queue.entries.isEmpty ||
        (entries != null && cloud.queue.entries.length != entries)) {
      throw StateError(
        '$strategyId is not held for lost edit access: standing '
        '${standing.name}, ${cloud.queue.entries.length} entries'
        '${entries == null ? '' : ', expected $entries'}',
      );
    }
    _heldForLostAccess.add(strategyId);
    return CloudStoreLine(
      'CLOUDSTORE $strategyId is held for lost edit access with '
      '${cloud.queue.entries.length} entries unsent; the run may end with '
      'them held',
      problem: false,
    );
  }

  Future<CloudStoreLine> nothingQueued(ProviderContainer c) async {
    final strategyId = storedCloudStrategy(c);
    final cloud = switch (await _storeOf(c).readStrategy(strategyId)) {
      Found(value: StrategyContent(sync: final CloudStrategy cloud)) => cloud,
      final other => throw StateError('$strategyId could not be read: $other'),
    };
    if (cloud.queue.entries.isNotEmpty) {
      throw StateError(
        '$strategyId still queues '
        '${[for (final entry in cloud.queue.entries) entry.id].join(', ')}',
      );
    }
    _heldForLostAccess.remove(strategyId);
    return CloudStoreLine(
      'CLOUDSTORE $strategyId queues nothing, standing '
      '${standingOf(cloud.queue).name}; the run must end with nothing held',
      problem: false,
    );
  }

  Future<List<CloudStoreLine>> beforeDeleting(
    ProviderContainer c,
    String folderName,
  ) async {
    final sender = _sending(c);
    if (sender == null || expected.isEmpty) return const [];
    final repository = c.read(convexStrategyRepositoryProvider);
    final inFolder = {
      for (final entry in await repository.fetchFolders())
        if (entry.folder.name == folderName)
          for (final listed
              in await repository.fetchStrategiesForFolder(entry.folder.id))
            listed.strategy.id,
    };
    final named = [
      for (final wanted in expected)
        if (inFolder.contains(wanted.id)) wanted,
    ];
    if (named.isEmpty) return const [];
    final names = named.map((wanted) => '"${wanted.name}"').join(', ');
    final deadline = DateTime.now().add(finalWait);
    while (sender.busy && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (sender.busy) {
      return [
        CloudStoreLine(
          'CLOUDSTORE $names was not compared with the server before the '
          'script deleted it: the sender was still in a step or had a call out',
          problem: true,
        ),
      ];
    }
    expected.removeWhere(named.contains);
    _comparedBeforeDeleting.addAll(named.map((wanted) => wanted.id));
    return _compareWithServer(
      c,
      sender.store.store,
      when: 'before the script deleted $names',
      expected: named,
      lagging: lagging,
    );
  }

  Future<List<CloudStoreLine>> beforeLosingAccess(ProviderContainer c) async {
    final sender = _sending(c);
    if (sender == null || expected.isEmpty) return const [];
    final named = [...expected];
    final names = named.map((wanted) => '"${wanted.name}"').join(', ');
    final deadline = DateTime.now().add(finalWait);
    while (sender.busy && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (sender.busy) {
      return [
        CloudStoreLine(
          'CLOUDSTORE $names was not compared with the server before the '
          'account lost access: the sender was still in a step or had a call '
          'out',
          problem: true,
        ),
      ];
    }
    expected.clear();
    _comparedBeforeDeleting.addAll(named.map((wanted) => wanted.id));
    return _compareWithServer(
      c,
      sender.store.store,
      when: 'before the account lost access to $names',
      expected: named,
      lagging: lagging,
    );
  }

  void _watchSender(ProviderContainer c) {
    final sender = _sending(c);
    if (sender == null || identical(sender, _watched)) return;
    unawaited(_senderViews?.cancel());
    _watched = sender;
    _senderReportsRead = 0;
    final first = CloudStoreLine(
      'CLOUDSTORE sender: ${_viewWords(sender.view)}',
      problem: false,
    );
    _senderLines.add(() => first);
    _senderViews = sender.views.listen((next) {
      final said = 'CLOUDSTORE sender at ${_clockTime(DateTime.now())}: '
          '${_viewWords(next)}';
      final stop = next.run.startsWith('ended') &&
          !_stoppedByTheScript &&
          !_threwForTheScript(sender);
      _senderLines.add(
        () => stop && _nothingToSend(c, sender, next)
            ? CloudStoreLine('$said$_nothingToSendWords', problem: false)
            : CloudStoreLine(said, problem: stop),
      );
    });
  }

  List<CloudStoreLine> drain(ProviderContainer c) {
    return _senderDrain(c);
  }

  List<CloudStoreLine> _senderDrain(ProviderContainer c) {
    _watchSender(c);
    final sender = _sending(c);
    final senderReports = <SenderReport>[];
    if (sender != null) {
      final SenderStore(:reports, :reportsDropped) = sender.store;
      senderReports.addAll(
        reports.skip(max(0, _senderReportsRead - reportsDropped)),
      );
      _senderReportsRead = reportsDropped + reports.length;
    }
    final lines = [
      for (final line in _senderLines) line(),
      for (final report in senderReports)
        if (_senderReportLine(report) case final line?)
          switch (report) {
            WriteNotMade(trouble: StoreShut()) when _stoppedByTheScript =>
              CloudStoreLine(
                '${line.text} (the script stopped the store)',
                problem: false,
              ),
            WriteNotMade(
              trouble: ResultNotStored(why: RefusedResults.words),
            ) =>
              CloudStoreLine(
                '${line.text} (the script refused it)',
                problem: false,
              ),
            _ => line,
          },
    ];
    _senderLines.clear();
    return lines;
  }

  Future<List<CloudStoreLine>> end(
    ProviderContainer c, {
    required DateTime lastStep,
  }) async {
    return _senderEnd(c, lastStep);
  }

  Future<List<CloudStoreLine>> _senderEnd(
    ProviderContainer c,
    DateTime lastStep,
  ) async {
    final sender = _sending(c);
    if (sender == null) {
      return [
        CloudStoreLine(
          'CLOUDSTORE the sender never started: '
          '${switch (c.read(cloudSenderProvider.notifier)) {
            CloudSenderNotifier(opened: final opened?) => _opened(opened),
            CloudSenderNotifier(openingThrew: final error?) =>
              'opening the store threw: $error',
            _ => 'the store had not opened',
          }}',
          problem: true,
        ),
      ];
    }
    final deadline = lastStep.add(finalWait);
    final stopping = await _senderStopped(c, deadline);
    if (sender.busy) {
      return [
        ..._senderDrain(c),
        ...stopping,
        const CloudStoreLine(
          'CLOUDSTORE the store was not compared with the server: the sender '
          'was still in a step or had a call out, so the store could still '
          'change',
          problem: true,
        ),
      ];
    }
    final left = await _workLeftOrHeld(sender.store.store);
    final asLeft = _heldAheadExcused(await _compareWithServer(
      c,
      sender.store.store,
      when: 'as the run left the store',
      expected: expected,
      lagging: lagging,
      comparedEarlier: _comparedBeforeDeleting.length,
    ));
    final reads = <String, int>{};
    for (final report in sender.store.reports) {
      if (report case ReadRecorded(:final why)) {
        reads[why] = (reads[why] ?? 0) + 1;
      }
    }
    return [
      ..._senderDrain(c),
      ...stopping,
      ...left,
      ...asLeft,
      CloudStoreLine(
        'CLOUDSTORE the sender made ${sender.reads} named reads, '
        '${reads.values.fold(0, (a, b) => a + b)} recorded'
        '${[
          for (final MapEntry(:key, :value) in reads.entries)
            ', $value because $key'
        ].join()}',
        problem: false,
      ),
    ];
  }

  Future<List<CloudStoreLine>> _senderStopped(
    ProviderContainer c,
    DateTime deadline,
  ) async {
    final sender = _sending(c);
    if (sender == null) return const [];
    sender.hold('the run ended');
    while (sender.busy) {
      if (DateTime.now().isAfter(deadline)) {
        return [
          CloudStoreLine(
            'CLOUDSTORE the sender had not finished by the end: '
            '${_viewWords(sender.view)}',
            problem: true,
          ),
        ];
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return [
      if (sender.ended case final why?)
        _nothingToSend(c, sender, sender.view)
            ? CloudStoreLine(
                'CLOUDSTORE the sender ended: $why$_nothingToSendWords',
                problem: false,
              )
            : CloudStoreLine(
                'CLOUDSTORE the sender ended: $why',
                problem: !_threwForTheScript(sender),
              ),
    ];
  }

  Future<List<CloudStoreLine>> _workLeft(LibraryStore store) async => [
        for (final (strategyId, cloud) in await _cloudQueues(store)) ...[
          for (final entry in cloud.queue.entries)
            CloudStoreLine(
              'CLOUDSTORE work left in the queue of $strategyId: ${entry.id} '
              '${cloud.views[entry.id]?.state}',
              problem: true,
            ),
          ..._landedLines(strategyId, cloud),
        ],
      ];

  Future<List<CloudStoreLine>> _workLeftOrHeld(LibraryStore store) async {
    final queues = await _cloudQueues(store);
    final held = {
      for (final (strategyId, cloud) in queues)
        if (_heldForLostAccess.contains(strategyId) &&
            standingOf(cloud.queue) == Standing.editAccessLost)
          strategyId,
    };
    final stillHeld = {
      for (final (_, cloud) in queues)
        for (final entry in cloud.queue.entries)
          if (_leftHeld.contains(entry.id) &&
              cloud.views[entry.id]?.state is NeedsUser)
            entry.id,
    };
    return [
      for (final line in await _workLeft(store))
        if (line.problem &&
            held.any((strategyId) => line.text.startsWith(
                'CLOUDSTORE work left in the queue of $strategyId:')))
          CloudStoreLine(
            '${line.text}, held for lost edit access as the script expects',
            problem: false,
          )
        else if (line.problem &&
            stillHeld.any((opId) => line.text.contains(': $opId ')))
          CloudStoreLine(
            '${line.text}, held for the player as the script expects',
            problem: false,
          )
        else if (line.problem &&
            _stillStopped() &&
            _leftUnsent.any((opId) => line.text.contains(': $opId ')))
          CloudStoreLine(
            '${line.text}, kept unsent while sending is stopped, as the '
            'script expects',
            problem: false,
          )
        else
          line,
    ];
  }

  List<CloudStoreLine> _heldAheadExcused(List<CloudStoreLine> lines) => [
        for (final line in lines)
          if (line.problem && _heldAhead(line.text))
            CloudStoreLine(
              '${line.text}, ahead with work held for lost edit access as '
              'the script expects',
              problem: false,
            )
          else if (line.problem &&
              _stillStopped() &&
              _keptUnsentItems.any(
                (item) => line.text.endsWith('item $item: only in the store'),
              ))
            CloudStoreLine(
              '${line.text}, kept unsent while sending is stopped, as the '
              'script expects',
              problem: false,
            )
          else
            line,
      ];

  bool _heldAhead(String text) {
    for (final strategyId in _heldForLostAccess) {
      final prefix = RegExp(r'^CLOUDSTORE compared [^:]+: '
          '${RegExp.escape(strategyId)}: ');
      final match = prefix.firstMatch(text);
      if (match == null) continue;
      final ahead = _olderRevision.firstMatch(text.substring(match.end));
      if (ahead != null && int.parse(ahead[2]!) > int.parse(ahead[3]!)) {
        return true;
      }
    }
    return false;
  }

  static List<CloudStoreLine> _landedLines(
    String strategyId,
    CloudStrategy cloud,
  ) {
    final reading = Retiring.landedByPage(cloud)
        .values
        .fold(0, (count, works) => count + works.length);
    final onRecord = _onRecordForUndo(cloud);
    final waiting = cloud.queue.landed.length - reading - onRecord;
    return [
      if (onRecord > 0)
        CloudStoreLine(
          'CLOUDSTORE $onRecord deletes of $strategyId kept on record for an '
          'undo',
          problem: false,
        ),
      if (reading > 0)
        CloudStoreLine(
          'CLOUDSTORE $reading landed ops of $strategyId wait for a result '
          'to show them',
          problem: false,
        ),
      if (waiting > 0)
        CloudStoreLine(
          'CLOUDSTORE $waiting landed ops of $strategyId: '
          '${StallExit.landedItemNotShown.title.toLowerCase()}',
          problem: false,
        ),
    ];
  }

  List<CloudStoreLine> closeFailed(ProviderContainer c, Object error) {
    return [
      CloudStoreLine(
        'CLOUDSTORE closing the store failed: $error',
        problem: true,
      ),
    ];
  }

  Future<List<CloudStoreLine>> readBack(ProviderContainer c) async {
    return _heldAheadExcused(await _namedReadBack(
        c, expected, lagging, _comparedBeforeDeleting.length));
  }
}

Future<List<CloudStoreLine>> _namedReadBack(
  ProviderContainer c,
  List<ExpectedStrategy> expected,
  List<LaggingRow> lagging,
  int comparedEarlier,
) async {
  final sender = _sending(c);
  final opened = c.read(cloudSenderProvider.notifier).opened;
  if (sender == null || opened is! LibraryStoreReady) return const [];
  if (c.read(libraryStoreProvider) is! LibraryStoreClosed) {
    return const [
      CloudStoreLine(
        'CLOUDSTORE read back skipped: the store was not closed',
        problem: true,
      ),
    ];
  }
  switch (await openLibraryStore(opened.place, build: sender.build)) {
    case LibraryStoreReady(:final store, :final closeEngine):
      try {
        return await _compareWithServer(
          c,
          store,
          when: 'after reopening the store',
          expected: expected,
          lagging: lagging,
          comparedEarlier: comparedEarlier,
        );
      } finally {
        await store.close();
        await closeEngine();
      }
    case final other:
      return [
        CloudStoreLine(
          'CLOUDSTORE read back could not reopen the store: ${_opened(other)}',
          problem: true,
        ),
      ];
  }
}

Future<List<CloudStoreLine>> _compareWithServer(
  ProviderContainer c,
  LibraryStore store, {
  required String when,
  required List<ExpectedStrategy> expected,
  required List<LaggingRow> lagging,
  int comparedEarlier = 0,
}) async {
  final signedIn = switch (c.read(authProvider).user?.id) {
    final String id when id.isNotEmpty => Account(id),
    _ => null,
  };
  if (signedIn == null) {
    if (expected.isEmpty && _storedCloudStrategies(store).isEmpty) {
      return const [];
    }
    return [
      CloudStoreLine(
        'CLOUDSTORE compared $when: nobody is signed in at the end, so the '
        'server\'s copy cannot be read as the store\'s account and the store '
        'was not compared',
        problem: true,
      ),
    ];
  }
  final repository = c.read(convexStrategyRepositoryProvider);
  final open = c.read(strategyProvider).strategyId;
  final shown = c.read(strategyPageSessionProvider).activePageId;
  final held = await compareStoreWithServer(
    store,
    signedIn: signedIn,
    watched: {
      if ((open, shown) case (final open?, final shown?)) open: {shown},
    },
    server: (
      pageList: (strategyId) => repository.readPageListAs(
            strategyId,
            accountSubject: signedIn.subject,
          ),
      page: (strategyId, pageId) => repository.readPageAs(
            strategyPublicId: strategyId,
            pagePublicId: pageId,
            accountSubject: signedIn.subject,
          ),
    ),
  );
  return comparisonLines(
    when: when,
    readAs: signedIn.subject,
    held: held,
    expected: expected,
    lagging: lagging,
    comparedEarlier: comparedEarlier,
  );
}

typedef ServerReads = ({
  Future<RemotePageList> Function(String strategyId) pageList,
  Future<RemotePageSnapshot> Function(String strategyId, String pageId) page,
});

Future<List<ServerComparison>> compareStoreWithServer(
  LibraryStore store, {
  required Account signedIn,
  required ServerReads server,
  Map<String, Set<String>>? watched,
}) async {
  final library = store.library;
  final summaries = library is LibraryOpen
      ? library.list.strategies
      : const <StrategySummary>[];
  final held = <ServerComparison>[];
  for (final summary in summaries) {
    final owner = switch (summary.sync) {
      KeptInCloud(owner: OwnedBy(:final account)) ||
      CloudUnverified(owner: OwnedBy(:final account)) =>
        account,
      _ => null,
    };
    if (owner == null) continue;
    held.add(
      (
        strategyId: summary.publicId,
        name: summary.name,
        verdict: owner == signedIn
            ? await _againstServer(
                store,
                summary.publicId,
                signedIn,
                server,
                watched: watched?[summary.publicId] ?? const {},
                watchesKnown: watched != null,
              )
            : NotCompared(
                'the work of ${owner.subject} while signed in as '
                '${signedIn.subject}',
              ),
      ),
    );
  }
  return held;
}

Future<StoreVerdict> _againstServer(
  LibraryStore store,
  String strategyId,
  Account signedIn,
  ServerReads server, {
  Set<String> watched = const {},
  bool watchesKnown = false,
}) async {
  final rows = ServerRows();
  final unjudged = <String>[];
  final RemotePageList list;
  final List<String> neverHeld;
  var compared = 0;
  try {
    list = await server.pageList(strategyId);
    switch (pageListRead(list)) {
      case RowsRead(:final value):
        rows.header(value);
      case RowsUnreadable(:final problem):
        return Compared(
          pages: list.pages.length,
          unjudged: [
            'the page list: the server rows could not be read: $problem'
          ],
          differences: null,
          compared: 0,
        );
    }
    final listed = [for (final page in list.pages) page.page.publicId];
    final notRead = await _pagesReadAsNotRead(store, strategyId, listed);
    final queue = await _normalQueueOf(store, strategyId);
    if (notRead.isNotEmpty && queue == null) {
      return NotCompared(
        'held in the queue, and the store gives no content for '
        '${notRead.join(', ')}',
      );
    }
    neverHeld = [
      for (final pageId in notRead)
        if (await _holdsNothingFor(store, strategyId, pageId, queue!)) pageId,
    ];
    for (final pageId in notRead) {
      if (!neverHeld.contains(pageId)) {
        unjudged.add(
          'page $pageId: the store holds rows or owes a read for it, and '
          'reads it as not read',
        );
      }
    }
    for (final pageId in listed) {
      if (notRead.contains(pageId)) continue;
      switch (pageRead(await server.page(strategyId, pageId), appCanRead)) {
        case RowsRead(:final value):
          rows.page(value);
          compared++;
        case RowsUnreadable(:final problem):
          unjudged
              .add('page $pageId: the server rows could not be read: $problem');
      }
    }
  } catch (error) {
    return NotCompared('could not read the server\'s copy: $error');
  }
  final behind = <String>[];
  if (watchesKnown) {
    final cloud = switch (await store.readStrategy(strategyId)) {
      Found(value: StrategyContent(sync: final CloudStrategy cloud)) => cloud,
      _ => null,
    };
    for (final pageId in rows.elements.keys) {
      if (cloud == null || watched.contains(pageId)) continue;
      if (_queueTouches(cloud.queue, pageId)) continue;
      final sent = rows.pages[pageId];
      if (sent == null) continue;
      if (await store.readPage(strategyId, pageId)
          case Found(value: final shown)
          when storeBehindOnPage(
            shown: shown,
            page: sent,
            settings: rows.settings[pageId],
            elements: rows.elements[pageId] ?? const {},
            lineupGroups: rows.lineupGroups[pageId] ?? const {},
          )) {
        behind.add(pageId);
      }
    }
  }
  return Compared(
    pages: list.pages.length,
    unjudged: unjudged,
    differences: await differencesFromServer(
      store,
      strategyId,
      rows,
      account: signedIn,
      pages: behind.isEmpty
          ? null
          : {
              for (final pageId in rows.elements.keys)
                if (!behind.contains(pageId)) pageId,
            },
    ),
    neverHeld: neverHeld,
    behind: behind,
    compared: compared - behind.length,
  );
}

bool _queueTouches(CloudQueue queue, String pageId) =>
    owedReads(queue).contains(PageResult(pageId)) ||
    queue.entries.any(
      (entry) => entry is PendingOp && pagesOf(entry).contains(pageId),
    ) ||
    queue.strategy.setAside.count > 0;

Future<List<String>> _pagesReadAsNotRead(
  LibraryStore store,
  String strategyId,
  List<String> pageIds,
) async =>
    [
      for (final pageId in pageIds)
        if (await store.readPage(strategyId, pageId)
            case Found(value: PageContent(content: ContentNotRead())))
          pageId,
    ];

Future<CloudQueue?> _normalQueueOf(
  LibraryStore store,
  String strategyId,
) async =>
    switch (await store.readStrategy(strategyId)) {
      Found(value: StrategyContent(sync: CloudStrategy(:final queue))) => queue,
      _ => null,
    };

Future<bool> _holdsNothingFor(
  LibraryStore store,
  String strategyId,
  String pageId,
  CloudQueue queue,
) async =>
    !owedReads(queue).contains(PageResult(pageId)) &&
    switch (await store.storesAnythingOnPage(strategyId, pageId)) {
      Done(value: false) => true,
      _ => false,
    };

sealed class StoreVerdict {
  const StoreVerdict();
}

final class Compared extends StoreVerdict {
  const Compared({
    required this.pages,
    required this.unjudged,
    required this.differences,
    required this.compared,
    this.neverHeld = const [],
    this.behind = const [],
  });

  final int pages;
  final List<String> unjudged;
  final List<String>? differences;
  final List<String> neverHeld;
  final List<String> behind;
  final int compared;
}

final class NotCompared extends StoreVerdict {
  const NotCompared(this.why);

  final String why;
}

typedef ServerComparison = ({
  String strategyId,
  String name,
  StoreVerdict verdict,
});

final _olderRevision = RegExp(
  r'^page \S+: item (\S+): the store holds (?:live|deleted) at revision '
  r'(\d+), the server sent (?:live|deleted) at revision (\d+)$',
);

LaggingRow? excusedBy(String difference, List<LaggingRow> lagging) {
  final match = _olderRevision.firstMatch(difference);
  if (match == null) return null;
  final [row!, held!, sent!] = [match[1], match[2], match[3]];
  if (int.parse(held) >= int.parse(sent)) return null;
  return lagging.where((lag) => lag.row == row).firstOrNull;
}

List<CloudStoreLine> comparisonLines({
  required String when,
  required String readAs,
  required List<ServerComparison> held,
  required List<ExpectedStrategy> expected,
  required List<LaggingRow> lagging,
  int comparedEarlier = 0,
}) {
  bool names(ExpectedStrategy wanted, ServerComparison comparison) =>
      comparison.strategyId == wanted.id;
  return [
    if (expected.isEmpty && comparedEarlier == 0)
      CloudStoreLine(
        'CLOUDSTORE compared $when: the script names no strategy it expects '
        'the store to hold',
        problem: true,
      ),
    for (final wanted in expected)
      if (!held.any((comparison) =>
          names(wanted, comparison) && comparison.verdict is Compared))
        CloudStoreLine(
          'CLOUDSTORE compared $when: ${wanted.id} "${wanted.name}" got no '
          'verdict: '
          '${switch (held.where((comparison) => names(wanted, comparison)).firstOrNull) {
            (verdict: NotCompared(:final why), strategyId: _, name: _) => why,
            _ => 'the store does not hold it',
          }}',
          problem: true,
        ),
    for (final (:strategyId, :name, :verdict) in held)
      ...switch (verdict) {
        NotCompared(:final why) => [
            CloudStoreLine(
              'CLOUDSTORE compared $when: $strategyId "$name" not compared: '
              '$why',
              problem: false,
            ),
          ],
        Compared(
          :final pages,
          :final unjudged,
          :final differences,
          :final neverHeld,
          :final behind,
          :final compared,
        ) =>
          [
            if (behind.isNotEmpty)
              CloudStoreLine(
                'CLOUDSTORE compared $when: $strategyId ${behind.length} '
                '${behind.length == 1 ? 'page' : 'pages'} not judged: read '
                'before a teammate\'s change and not open since: '
                '${behind.join(', ')}',
                problem: false,
                unjudgedPages: [
                  for (final pageId in behind) '$strategyId/$pageId',
                ],
              ),
            if (neverHeld.isNotEmpty)
              CloudStoreLine(
                'CLOUDSTORE compared $when: $strategyId ${neverHeld.length} '
                'pages the store never held, not compared: '
                '${neverHeld.join(', ')}',
                problem: false,
              ),
            if (unjudged.isNotEmpty || differences == null)
              CloudStoreLine(
                'CLOUDSTORE compared $when: $strategyId has a result of the '
                'server\'s with no verdict: '
                '${[
                  ...unjudged,
                  if (differences == null) 'the strategy'
                ].join('; ')}',
                problem: true,
              ),
            if (differences != null &&
                differences.isEmpty &&
                (compared > 0 || pages == 0))
              CloudStoreLine(
                compared == pages
                    ? 'CLOUDSTORE compared $when: $strategyId equal to the '
                        'server\'s copy read as $readAs, $pages pages'
                    : 'CLOUDSTORE compared $when: $strategyId the $compared '
                        'pages compared equal to the server\'s copy read as '
                        '$readAs, ${pages - compared} of $pages pages not '
                        'compared',
                problem: false,
              ),
            for (final difference in differences ?? const <String>[])
              switch (excusedBy(difference, lagging)) {
                (:final why, row: _) => CloudStoreLine(
                    'CLOUDSTORE compared $when: $strategyId behind the server '
                    'on a row the script named ($why): $difference',
                    problem: false,
                  ),
                null => CloudStoreLine(
                    'CLOUDSTORE compared $when: $strategyId: $difference',
                    problem: true,
                  ),
              },
          ],
      },
  ];
}

CloudStoreLine? _senderReportLine(SenderReport report) => switch (report) {
      EventsWritten(:final strategyId, :final events, :final batch) =>
        CloudStoreLine(
          'CLOUDSTORE recorded for $strategyId'
          '${batch == null ? '' : ' (${batch.ops.length} ops sent as client ${batch.clientId})'}: '
          '${events.map(_eventWords).join('; ')}',
          problem: false,
        ),
      EventNotApplied(:final strategyId, :final why) => CloudStoreLine(
          'CLOUDSTORE the queue of $strategyId did not apply an event: $why',
          problem: false,
        ),
      SessionOpenedFor(:final strategyId, :final session, :final stamp) =>
        CloudStoreLine(
          'CLOUDSTORE the sender opened session $session of $strategyId for '
          'connection ${stamp.connection} and ${stamp.account?.subject}',
          problem: false,
        ),
      ReadRecorded(:final strategyId, :final read, :final why) =>
        CloudStoreLine(
          'CLOUDSTORE read $read of $strategyId as its account ($why)',
          problem: false,
        ),
      BatchSentAs(:final strategyId, :final batch) => CloudStoreLine(
          'CLOUDSTORE sending attempt ${batch.attempt} of $strategyId in '
          'session ${batch.session}: '
          '${switch (batch.unchecked) {
            [] => 'every op checked',
            final live =>
              'unchecked ${live.join(', ')} on basis ${batch.basis}',
          }}'
          '${batch.ops.length > batch.unchecked.length && batch.unchecked.isNotEmpty ? ', the rest checked' : ''}',
          problem: false,
        ),
      UncheckedWithoutBasis(:final strategyId, :final batch) => CloudStoreLine(
          'CLOUDSTORE attempt ${batch.attempt} of $strategyId went out with '
          'unchecked ops ${batch.unchecked.join(', ')} and no basis, and the '
          'server refused it for that: the queue must never send this',
          problem: true,
        ),
      StoredRowsRefused(:final strategyId, :final refusal) => CloudStoreLine(
          'CLOUDSTORE the rows stored for $strategyId disagree with its '
          'queue, so the store refuses it: ${refusal.reason}',
          problem: true,
        ),
      StoredResultsDroppedReport(:final strategyId, :final dropped) =>
        CloudStoreLine(
          'CLOUDSTORE the stored results of $strategyId could not be read '
          '(${dropped.group}: ${dropped.problem}), so the store dropped them '
          'and starts its results again from the rows it holds',
          problem: false,
        ),
      HeldRowsNotRead(:final strategyId, :final why) => CloudStoreLine(
          'CLOUDSTORE the rows the store holds for a watched page of '
          '$strategyId could not be read ($why), so its next answer is '
          'decoded whole',
          problem: true,
        ),
      WriteNotMade(:final strategyId, :final trouble) => CloudStoreLine(
          'CLOUDSTORE a write for $strategyId was not made '
          '(${trouble.runtimeType}): ${trouble.why}',
          problem: true,
        ),
    };

String _clockTime(DateTime time) => '${time.hour.toString().padLeft(2, '0')}:'
    '${time.minute.toString().padLeft(2, '0')}:'
    '${time.second.toString().padLeft(2, '0')}.'
    '${time.millisecond.toString().padLeft(3, '0')}';

String _eventWords(QueueEvent event) => switch (event) {
      OpAnswered(
        :final attempt,
        answer: AppliedAnswer(:final opId, :final revision)
      ) =>
        'attempt $attempt: $opId applied at revision $revision',
      OpAnswered(
        :final attempt,
        answer: NoopAnswer(:final opId, :final revision, :final replay)
      ) =>
        'attempt $attempt: $opId changed nothing at revision $revision (${replay.name})',
      OpAnswered(:final attempt, answer: NoopWithoutRevision(:final opId)) =>
        'attempt $attempt: $opId changed nothing',
      OpAnswered(
        :final attempt,
        answer: RejectedAnswer(:final opId, :final reason)
      ) =>
        'attempt $attempt: $opId rejected (${reason.wireName})',
      OpAnswered(
        :final attempt,
        answer: FailedAnswer(:final opId, :final code)
      ) =>
        'attempt $attempt: $opId failed ($code)',
      TransportFailed(:final attempt, :final failure) =>
        'attempt $attempt: no answer (${failure.name})',
      BatchRefused(:final attempt, :final refusal) =>
        'attempt $attempt refused whole (${refusal.name})',
      BatchAccountMismatch(:final attempt) =>
        'attempt $attempt refused for another account',
      ClaimReleased(:final attempt) => 'attempt $attempt given back unsent',
      UserUsedCloud(:final opId) =>
        'the user took the cloud\'s version of $opId',
      ServerTimeHeld(:final serverTime, :final session) =>
        'server time $serverTime held for session $session',
      _ => '${event.runtimeType}',
    };

String _opened(LibraryStoreOpened opened) => switch (opened) {
      LibraryStoreReady() => 'opened',
      LibraryStoreHeldElsewhere() => 'held by another instance of the app',
      LibraryStoreRefused(:final failure) =>
        '${storageFailureWords(failure, StoreStep.opening)} ($failure)',
      LibraryStoreTooSmall(:final maxKeyLength) =>
        'the engine holds keys of only $maxKeyLength characters',
      LibraryStoreStopped(:final failure) => 'stopped: $failure',
    };

Future<String> waitStoreItemAhead(
  ProviderContainer c,
  String itemId,
  Duration within,
) async {
  final owner = c.read(storeOwnedProvider);
  final page = c.read(strategyPageSessionProvider).activePageId;
  if (owner == null || page == null) {
    throw StateError('no store-owned page is shown');
  }
  final key = EntitySyncKey.element(page, itemId);
  final until = DateTime.now().add(within);
  while (true) {
    final read = await owner.store.readPage(owner.strategyId, page);
    final drawn = c.read(activePageLiveSyncProvider.notifier).hydratedBase(key);
    final stored = switch (read) {
      Found(:final value) => [
          for (final row in value.elements)
            if (row case ReadableElementRow(:final revision)
                when row.publicId == itemId)
              revision,
        ].firstOrNull,
      _ => null,
    };
    if (drawn != null && stored != null && stored > drawn.revision) {
      return 'CLOUDSTORE the store holds $itemId at revision $stored; the '
          'canvas drew it at ${drawn.revision}';
    }
    if (DateTime.now().isAfter(until)) {
      throw StateError('the store did not move past the canvas\'s $itemId '
          'within ${within.inSeconds} s: canvas ${drawn?.revision}, store '
          '$stored');
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

String expectStoreHeldForPlayer(ProviderContainer c) {
  final facts = c.read(strategySaveStateProvider).storeOwned;
  final held = [
    for (final report in _storeCommitReports(c))
      if (report.contains('for the player')) report,
  ];
  final chip = c.read(cloudSyncStatusProvider);
  if (facts == null ||
      held.isEmpty ||
      facts.canvasAheadOfStore ||
      facts.storeAheadOfServer is! StoreNeedsUser ||
      chip != CloudSyncStatus.attention) {
    throw StateError('the store does not hold the change for the player: '
        'held $held, canvas ahead ${facts?.canvasAheadOfStore}, store '
        '${facts?.storeAheadOfServer.runtimeType}, sync button $chip');
  }
  return 'CLOUDSTORE ${held.last} The sync button needs the player.';
}

Future<String> exportCloudIca(ProviderContainer c) async {
  final open = c.read(strategyProvider).strategyId;
  if (open == null) throw StateError('no strategy is open');
  final watch = Stopwatch()..start();
  if (!await c.read(cloudStrategyExporterProvider)(open)) {
    throw StateError('the export of $open wrote no file');
  }
  return 'CLOUDSTORE exported $open as .ica after '
      '${watch.elapsedMilliseconds} ms';
}

Future<String> waitPositions(
  ProviderContainer c,
  String positionsJson,
  Duration within,
) async {
  final written = (jsonDecode(positionsJson) as Map).cast<String, Object?>();
  final watch = Stopwatch()..start();
  List<String> wrong() {
    final onPage = {
      ...placedPositions(c),
    };
    return [
      for (final MapEntry(key: id, value: at) in written.entries)
        switch ((at, onPage[id])) {
          ([final num dx, final num dy], final now?)
              when (now - Offset(dx.toDouble(), dy.toDouble())).distance <
                  0.5 =>
            null,
          ([final num dx, final num dy], final now) =>
            '$id: written at ($dx, $dy), now ${now == null ? 'not on the page' : '(${now.dx}, ${now.dy})'}',
          _ => '$id: $at is not a position',
        },
    ].nonNulls.toList();
  }

  while (wrong().isNotEmpty) {
    if (watch.elapsed > within) throw StateError(wrong().join('; '));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return 'CLOUDSTORE every agent written is where it was written after '
      '${watch.elapsedMilliseconds} ms';
}

Future<String> expectIcaPositions(String icaPath, String positionsJson) async {
  final written = (jsonDecode(positionsJson) as Map).cast<String, Object?>();
  final archive = ZipDecoder().decodeBytes(await File(icaPath).readAsBytes());
  final strategy = archive.files.firstWhere(
    (file) => file.isFile && file.name.endsWith('.json'),
    orElse: () => throw StateError('$icaPath holds no strategy'),
  );
  final found = <String, Offset>{};
  void walk(Object? node) {
    switch (node) {
      case {
            'id': final String id,
            'position': {'dx': final num dx, 'dy': final num dy}
          }
          when written.containsKey(id):
        found[id] = Offset(dx.toDouble(), dy.toDouble());
      case {
            'id': final String id,
            'agent': {'position': {'dx': final num dx, 'dy': final num dy}}
          }
          when written.containsKey(id):
        found[id] = Offset(dx.toDouble(), dy.toDouble());
      case final Map<String, Object?> map:
        map.values.forEach(walk);
      case final List<Object?> list:
        list.forEach(walk);
    }
  }

  walk(jsonDecode(utf8.decode(strategy.content as List<int>)));
  String? wrongAt(String id, Object? at) => switch (at) {
        [final num dx, final num dy] => switch (found[id]) {
            final inFile?
                when (inFile - Offset(dx.toDouble(), dy.toDouble())).distance <
                    0.5 =>
              null,
            final inFile =>
              '$id: on the canvas at ($dx, $dy), in the file at $inFile',
          },
        _ => '$id: $at is not a position',
      };
  final wrong = [
    for (final MapEntry(key: id, value: at) in written.entries)
      if (wrongAt(id, at) case final why?) why,
  ];
  if (wrong.isNotEmpty) throw StateError(wrong.join('; '));
  return 'CLOUDSTORE $icaPath holds ${found.length} item(s) where the canvas '
      'had them';
}

final _containerRef = Provider<Ref>((ref) => ref);

List<StrategyImageKey> _picturesShown(ProviderContainer c) => [
      for (final image in c.read(placedImageProvider).images)
        (id: image.pictureId, fileExtension: image.fileExtension),
      for (final link in c.read(lineUpProvider).links)
        for (final image in link.images)
          (id: image.id, fileExtension: image.fileExtension),
    ];

String uploadsQueued(ProviderContainer c, String when) {
  final jobs = c.read(cloudMediaUploadQueueProvider).jobs;
  return 'UPLOADS ${jobs.length} queued $when: ${[
    for (final job in jobs)
      '${job.assetPublicId} saved=${job.referenceDurable} '
          'failed=${job.isFailed}',
  ].join(', ')}';
}

Future<String> expectUploadsQueued(
  ProviderContainer c,
  int count,
  Duration within,
) async {
  final until = DateTime.now().add(within);
  int queued() => c.read(cloudMediaUploadQueueProvider).jobs.length;
  while (queued() != count && DateTime.now().isBefore(until)) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  final words = uploadsQueued(c, 'after ${within.inSeconds} s at most');
  if (queued() != count) throw StateError('$words; expected $count');
  return words;
}

Future<String> expectPictureUploadsQueued(ProviderContainer c) async {
  final open = c.read(strategyProvider).strategyId;
  final pictures = {for (final picture in _picturesShown(c)) picture.id};
  if (pictures.isEmpty) throw StateError('no picture is on the page');
  final jobs = c.read(cloudMediaUploadQueueProvider).jobsForStrategy(open);
  final queued = {
    for (final job in jobs)
      if (job.referenceDurable && !job.isFailed) job.assetPublicId,
  };
  final notQueued = pictures.difference(queued);
  if (notQueued.isNotEmpty) {
    throw StateError('not queued with a saved reference: $notQueued; jobs '
        '${[
      for (final job in jobs)
        '${job.assetPublicId} '
            'saved=${job.referenceDurable} failed=${job.isFailed}'
    ]}');
  }
  return 'CLOUDSTORE every picture on the page waits to upload with its '
      'reference saved: $pictures';
}

Future<String> expectPicturesServed(
  ProviderContainer c, {
  required bool drawn,
  required Duration within,
}) async {
  final open = c.read(strategyProvider).strategyId;
  if (open == null) throw StateError('no strategy is open');
  final repository = c.read(convexStrategyRepositoryProvider);
  final watch = Stopwatch()..start();
  while (true) {
    final pictures = _picturesShown(c);
    final missing = <String>[];
    for (final picture in pictures) {
      final url = await repository.getImageAssetUrl(
        strategyPublicId: open,
        assetPublicId: picture.id,
      );
      final source = readStrategyImageSourceOf(c.read(_containerRef), picture);
      if (url == null || url.isEmpty) {
        missing.add('${picture.id}: the server serves no picture');
      } else if (drawn &&
          source is! RemoteImageUrl &&
          source is! LocalImageFile) {
        missing.add('${picture.id}: drawn from ${source.runtimeType}');
      }
    }
    if (pictures.isNotEmpty && missing.isEmpty) {
      return 'CLOUDSTORE the server serves every picture on the page'
          '${drawn ? ', each drawn' : ''}: '
          '${[for (final picture in pictures) picture.id]} after '
          '${watch.elapsedMilliseconds} ms';
    }
    if (watch.elapsed > within) {
      throw StateError(
          pictures.isEmpty ? 'no picture is on the page' : missing.join('; '));
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
}
