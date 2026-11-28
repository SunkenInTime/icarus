import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/collab/editor_subscriptions_provider.dart';
import 'package:icarus/providers/collab/held_page_watch.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';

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
