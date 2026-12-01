import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/collab/editor_subscriptions_provider.dart';
import 'package:icarus/providers/collab/held_page_watch.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/transition_provider.dart';
import 'package:icarus/strategy/canvas_shows.dart';
import 'package:icarus/widgets/editor_toolbar.dart';

String holdPageWatch() {
  HeldPageWatch.hold();
  return 'PAGEWATCH held: a page watch that ends now waits for the driver';
}

String releasePageWatch() {
  final waiting = [...HeldPageWatch.waiting];
  HeldPageWatch.release();
  return 'PAGEWATCH released; the watch of ${_named(waiting)} ends now';
}

Future<String> waitPageWatchHeld(ProviderContainer c, num seconds) async {
  final until = DateTime.now().add(
    Duration(milliseconds: (seconds * 1000).round()),
  );
  while (HeldPageWatch.waiting.isEmpty) {
    if (DateTime.now().isAfter(until)) {
      throw StateError(
        'no page watch tried to end within $seconds s; ${_shown(c)}',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  return 'PAGEWATCH the watch of ${_named(HeldPageWatch.waiting)} is waiting '
      'to end; ${_shown(c)}';
}

String _named(List<String> pages) =>
    pages.isEmpty ? 'no page' : 'page ${pages.join(', ')}';

String _shown(ProviderContainer c) {
  final remote = c.read(remoteEditorSnapshotProvider).valueOrNull?.activePage;
  return 'session page ${c.read(strategyPageSessionProvider).activePageId}, '
      'server copy of page ${remote?.page.publicId}, '
      'agents on the canvas [${[
    for (final agent in c.read(agentProvider)) agent.id,
  ].join(', ')}]';
}

Future<String> expectServerPages(
  ProviderContainer c,
  String itemId, {
  required int pages,
}) async {
  final strategyId =
      c.read(remoteEditorSnapshotProvider.notifier).activeStrategyPublicId;
  if (strategyId == null) throw StateError('no cloud strategy is open');
  final subscriptions = c.read(editorSubscriptionsProvider);
  final shell = await subscriptions.readShell(strategyId);
  final listed = [...shell.pages]
    ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
  final number = {
    for (final (index, page) in listed.indexed) page.publicId: index + 1,
  };
  final onServer = <String>{};
  for (final page in listed) {
    final read = await subscriptions.readPage(
      strategyPublicId: strategyId,
      pagePublicId: page.publicId,
    );
    if (read.elements.any((row) => row.publicId == itemId && !row.deleted)) {
      onServer.add(page.publicId);
    }
  }
  final queued = <String>{
    for (final pending in c.read(strategyOpQueueProvider).pending)
      if (pending.op.entityPublicId == itemId &&
          pending.op.kind != StrategyOpKind.delete)
        if (pending.op.pagePublicId case final String page) page,
  };
  final holding = {...onServer, ...queued};
  String described(Set<String> ids) => ids.isEmpty
      ? 'no page'
      : [for (final id in ids) 'page ${number[id] ?? '?'} ($id)'].join(', ');
  final words = 'SERVERPAGES $itemId: on the server on ${described(onServer)}; '
      'queued for ${described(queued)}; ${listed.length} pages listed';
  if (holding.length != pages) {
    throw StateError('$words; expected on exactly $pages');
  }
  return words;
}

String expectShownPage(ProviderContainer c, int number) {
  final session = c.read(strategyPageSessionProvider);
  final strategyId = c.read(strategyProvider).strategyId;
  final pages = session.availablePageIds;
  if (strategyId == null || number < 1 || number > pages.length) {
    throw StateError('the open strategy has no page $number: $pages');
  }
  final expected = pages[number - 1];
  final shown = c.read(canvasShowsProvider.notifier).pageShownOf(strategyId);
  final words = 'SHOWNPAGE session page ${session.activePageId}, canvas shows '
      '$shown; page $number is $expected; agents on the canvas [${[
    for (final agent in c.read(agentProvider)) agent.id,
  ].join(', ')}]';
  if (session.activePageId != expected || shown != expected) {
    throw StateError('$words; expected page $number');
  }
  return words;
}

Future<String> deleteCloudFolder(ProviderContainer c, String name) async {
  final repository = c.read(convexStrategyRepositoryProvider);
  final named = [
    for (final entry in await repository.fetchFolders())
      if (entry.folder.name == name) entry.folder.id,
  ];
  if (named.length != 1) {
    throw StateError('${named.length} folders are named "$name"');
  }
  final folderId = named.single;
  final deleted = <String>[];
  for (final entry in await repository.fetchStrategiesForFolder(folderId)) {
    final shell = await repository.fetchShell(entry.strategy.id);
    await repository.deleteStrategy(
      strategyPublicId: entry.strategy.id,
      expectedRevision: shell.header.revision,
      withinFolderPublicId: folderId,
    );
    deleted.add('${entry.strategy.name} (${entry.strategy.id})');
  }
  await repository.deleteFolder(folderId);
  return 'CLOUDDELETE folder "$name" ($folderId) and the strategies in it: '
      '${deleted.isEmpty ? 'none' : deleted.join(', ')}';
}

Future<String> folderHolding(ProviderContainer c, String strategyId) async {
  final repository = c.read(convexStrategyRepositoryProvider);
  final holding = [
    for (final entry in await repository.fetchFolders())
      for (final listed
          in await repository.fetchStrategiesForFolder(entry.folder.id))
        if (listed.strategy.id == strategyId) entry.folder.name,
  ];
  if (holding.length != 1) {
    throw StateError('${holding.length} folders hold $strategyId');
  }
  return holding.single;
}

final _screenPages = <String, String>{};

String rememberScreenPage(ProviderContainer c, String tag) {
  final transition = c.read(transitionProvider);
  final strategyId = c.read(strategyProvider).strategyId;
  final canvas = strategyId == null
      ? null
      : c.read(canvasShowsProvider.notifier).pageShownOf(strategyId);
  final pictured =
      transition.phase == PageTransitionPhase.preparing && transition.hideView;
  final onScreen = switch (transition.phase) {
    PageTransitionPhase.preparing when pictured => transition.sourcePageId,
    PageTransitionPhase.animating => transition.targetPageId,
    _ => canvas,
  };
  if (onScreen == null) throw StateError('no page is on screen');
  _screenPages[tag] = onScreen;
  return 'SCREENPAGE $tag: page $onScreen is on screen; transition '
      '${transition.phase.name} from ${transition.sourcePageId} to '
      '${transition.targetPageId}, '
      '${pictured ? 'the captured picture of ${transition.sourcePageId} drawn '
          'over the canvas, showing [${[
          for (final widget in transition.allWidgets) widget.id,
        ].join(', ')}]' : 'no captured picture drawn'}; the canvas holds '
      'page $canvas with agents [${[
    for (final agent in c.read(agentProvider)) agent.id,
  ].join(', ')}]; session page '
      '${c.read(strategyPageSessionProvider).activePageId}';
}

Future<String> expectStrokeOn(ProviderContainer c, String tag) async {
  final onScreen =
      _screenPages[tag] ?? (throw StateError('no page was remembered as $tag'));
  final strategyId =
      c.read(remoteEditorSnapshotProvider.notifier).activeStrategyPublicId;
  if (strategyId == null) throw StateError('no cloud strategy is open');
  final subscriptions = c.read(editorSubscriptionsProvider);
  final shell = await subscriptions.readShell(strategyId);
  final listed = [...shell.pages]
    ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
  final strokes = <(String, String)>[];
  for (final page in listed) {
    final read = await subscriptions.readPage(
      strategyPublicId: strategyId,
      pagePublicId: page.publicId,
    );
    for (final row in read.elements) {
      if (row.elementType == 'drawing' && !row.deleted) {
        strokes.add((row.publicId, page.publicId));
      }
    }
  }
  final queued = [
    for (final pending in c.read(strategyOpQueueProvider).pending)
      if (pending.op.entityType == StrategyOpEntityType.element)
        pending.op.entityPublicId,
  ];
  String numbered(String pageId) =>
      'page ${listed.indexWhere((page) => page.publicId == pageId) + 1} '
      '($pageId)';
  final words = 'STROKE on the server: ${strokes.isEmpty ? 'none' : [
          for (final (id, page) in strokes) '$id on ${numbered(page)}',
        ].join(', ')}; on screen as it started: ${numbered(onScreen)}; '
      '${queued.length} element ops still queued';
  if (strokes.length != 1 || strokes.single.$2 != onScreen) {
    throw StateError('$words; expected one stroke, on the page on screen');
  }
  return words;
}

String endPageWatch() {
  final open =
      HeldPageWatch.open ?? (throw StateError('no page watch is open to end'));
  open.end();
  return 'PAGEWATCH ended the watch of page ${open.page} as the transport '
      'closes one';
}

String failPageWatch(bool fail) {
  final open =
      HeldPageWatch.open ?? (throw StateError('no page watch is open to fail'));
  if (!fail) {
    open.fail(null);
    return 'PAGEWATCH the watch of page ${open.page} answers as the server '
        'does again';
  }
  open.fail(StateError('an error the driver added to the page watch'));
  return 'PAGEWATCH the watch of page ${open.page} answered with an error, '
      'answers with it until it is let go, and is still open';
}

String pageWatchDown(bool down) {
  HeldPageWatch.down = down;
  return down
      ? 'PAGEWATCH down: every page watch that starts now fails with an '
          'error and ends'
      : 'PAGEWATCH up: page watches start again';
}

final _pageWatchCounts = <String, int>{};

String countPageWatches(String tag) {
  _pageWatchCounts[tag] = HeldPageWatch.started;
  return 'PAGEWATCHES $tag: ${HeldPageWatch.started} page watches started '
      'so far';
}

String expectNoNewPageWatch(String tag) {
  final before = _pageWatchCounts[tag] ??
      (throw StateError('no page watch count was kept as $tag'));
  final words = 'PAGEWATCHES ${HeldPageWatch.started} page watches started '
      'so far, $before at $tag';
  if (HeldPageWatch.started != before) {
    throw StateError('$words; expected none started since');
  }
  return words;
}

String? shownSyncTooltip() {
  String? tooltip;
  void visit(Element element) {
    if (element.widget
        case EditorToolbarButton(
          key: ValueKey<String>(:final value),
          tooltip: final shown,
        ) when value.startsWith('cloud-sync-button-')) {
      tooltip = shown;
      return;
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  return tooltip;
}

Future<String> expectSyncTooltip(String text, num seconds) async {
  final until = DateTime.now().add(
    Duration(milliseconds: (seconds * 1000).round()),
  );
  while (!(shownSyncTooltip()?.startsWith(text) ?? false) &&
      DateTime.now().isBefore(until)) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  final shown = shownSyncTooltip();
  final words = 'SYNCTOOLTIP "${shown ?? 'no sync chip'}"';
  if (!(shown?.startsWith(text) ?? false)) {
    throw StateError('$words; expected it to start with "$text"');
  }
  return words;
}
