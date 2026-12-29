part of '../drive_cloud_store.dart';

Future<List<CloudStoreLine>> _compareWithServer(
  ProviderContainer c,
  LibraryStore store, {
  required String when,
  required List<ExpectedStrategy> expected,
  required List<LaggingRow> lagging,
  bool mayNameNone = false,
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
    mayNameNone: mayNameNone,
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
  bool mayNameNone = false,
}) {
  bool names(ExpectedStrategy wanted, ServerComparison comparison) =>
      comparison.strategyId == wanted.id;
  return [
    if (expected.isEmpty && !mayNameNone)
      CloudStoreLine(
        'CLOUDSTORE compared $when: the script names no strategy it expects '
        'the store to hold; add {"storeExpect": true} while one is open, or '
        '{"storeExpect": "nothing"} if the script only looks',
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
      StoredTrashUnreadableReport(:final strategyId) => CloudStoreLine(
          'CLOUDSTORE the stored trash of $strategyId could not be read',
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
