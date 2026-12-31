part of '../drive.dart';

final Map<String, _StepHandler> _storeSteps = {
  'expectMigration': (c, step, value, nth) async {
    final expected = {...?(value as Map<String, dynamic>?)};
    bool matches() {
      try {
        migrationLines(c, expected: expected);
        return true;
      } on StoreStepFailed {
        return false;
      }
    }

    final until = DateTime.now().add(
      Duration(
          milliseconds: (((step['seconds'] ?? 0) as num) * 1000).round()),
    );
    while (!matches() && DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    (await _storeLines(
      Future.sync(() => migrationLines(c, expected: expected)),
    ))
        .forEach(_log);
  },
  'storeDoubtCommitOf': (c, step, value, nth) {
    SlowedEngine.doubtCommitOf = value as String;
    SlowedEngine.doubtedACommit = false;
    _cloudStore.stopArmed = true;
    _log('STORE the next commit that lands holding "$value" answers that '
        'it may not have');
  },
  'storeRefuseNextOpen': (c, step, value, nth) {
    SlowedEngine.refuseNextLease = true;
    _log('STORE the next open of the store is refused');
  },
  'expectStoreStopped': (c, step, value, nth) async {
    final wanted = value as bool;
    bool stopped() => c.read(libraryStoreStoppedProvider) != null;
    try {
      await _waitFor(
        () => stopped() == wanted,
        (step['seconds'] ?? 0) as num,
      );
    } on TimeoutException {
      throw StateError(
        'saving is ${stopped() ? 'stopped' : 'not stopped'}: the store is '
        '${c.read(libraryStoreProvider).runtimeType}',
      );
    }
    if (!wanted) _cloudStore.stopArmed = false;
    _log(
        'STORESTOPPED $wanted (${c.read(libraryStoreProvider).runtimeType})');
  },
  'expectLocalInStore': (c, step, value, nth) {
    final named = value as String;
    final held = switch (c.read(libraryStoreProvider)) {
      LibraryStoreReady(
        store: LibraryStore(library: LibraryOpen(:final list))
      ) =>
        list.strategies
            .where((summary) =>
                summary.name == named && summary.sync is KeptHere)
            .length,
      final other =>
        throw StateError('the store is not open: ${other.runtimeType}'),
    };
    if (held != 1) {
      throw StateError(
          'the open store holds $held local strategies named "$named"');
    }
    _log('STORELOCAL "$named" is in the open store once');
  },
  'recoverStops': (c, step, value, nth) {
    _cloudStore.recoversStops = true;
    _recoverStops(c);
    _log('STORE a stop is recovered by pressing Try again, as a player '
        'would');
  },
  'storeTryAgain': (c, step, value, nth) async {
    await c.read(tryStoreAgainProvider)();
    _log('STORE tried again: ${c.read(libraryStoreProvider).runtimeType}');
  },
  'openStoredCloudStrategy': (c, step, value, nth) {
    switch (StrategyView.open(
      Navigator.of(appNavigatorKey.currentContext!),
      asked: c.read(strategyProvider.notifier).askedByTheUserNow(),
      initialStrategyId: storedCloudStrategy(c),
      initialStrategySource: StrategySource.cloud,
    )) {
      case Pushed() || Refused():
        break;
    }
  },
  'breakConvexSignIn': (c, step, value, nth) async {
    _log(await breakConvexSignIn());
  },
  'restoreConvexSignIn': (c, step, value, nth) async {
    await c
        .read(authProvider.notifier)
        .reinitializeConvexAuth(source: 'driver');
    _log('CLOUDSTORE the app set up its Convex sign-in again');
  },
  'holdSender': (c, step, value, nth) {
    _log(holdSender(c));
  },
  'releaseSender': (c, step, value, nth) {
    _log(releaseSender(c));
  },
  'delayPageWatchEnd': (c, step, value, nth) {
    HeldPageWatch.endDelay = Duration(milliseconds: value as int);
    _log('PAGEWATCH a page watch that ends now waits $value ms first');
  },
  'endPageWatch': (c, step, value, nth) {
    _log(endPageWatch());
  },
  'pageWatchDown': (c, step, value, nth) {
    _log(pageWatchDown(value as bool));
  },
  'countPageWatches': (c, step, value, nth) {
    _log(countPageWatches(value as String));
  },
  'expectPageListening': (c, step, value, nth) async {
    _log(await expectPageListening(
      c,
      value as String,
      showsOnChip: step['showsOnChip'] as bool?,
      seconds: (step['seconds'] ?? 0) as num,
    ));
  },
  'expectSyncTooltip': (c, step, value, nth) async {
    _log(await expectSyncTooltip(
        value as String, (step['seconds'] ?? 0) as num));
  },
  'holdPageWatch': (c, step, value, nth) {
    _log(holdPageWatch());
  },
  'releasePageWatch': (c, step, value, nth) {
    _log(releasePageWatch());
  },
  'waitPageWatchHeld': (c, step, value, nth) async {
    _log(await waitPageWatchHeld(c, value as num));
  },
  'storeCompareBeforeLosingAccess': (c, step, value, nth) async {
    _logCloudStore(await _cloudStore.beforeLosingAccess(c));
  },
  'storeTimeWire': (c, step, value, nth) {
    HeldReads.timing = value == true ? _log : null;
    _log('CLOUDSTORE wire timing ${value == true ? 'on' : 'off'}');
  },
  'writeUnreadableOldWork': (c, step, value, nth) async {
    final open = c.read(strategyProvider).strategyId!;
    final account = c.read(authProvider).user!.id;
    final key = '${Uri.encodeComponent(account)}|'
        '${Uri.encodeComponent(open)}|unreadable-$value';
    await (await Hive.openBox<dynamic>(HiveBoxNames.strategyOutboxBox))
        .put(key, 'not a record');
    _log('OLDOUTBOX wrote $key, a record this version cannot read; the '
        'old outbox reads it at the next launch');
  },
  'senderStepThrows': (c, step, value, nth) {
    SenderStepThrows.arm((value as num).toInt());
    _log('CLOUDSTORE the store\'s sender throws at its next $value '
        'look${value == 1 ? '' : 's'} at the store');
  },
  'storeHoldReads': (c, step, value, nth) {
    HeldReads.hold();
    _log('CLOUDSTORE reads held: live ${value == 'pages' ? 'page ' : ''}'
        'results wait until released, in the order they arrive; answers '
        'to sends go through');
  },
  'storeRefuseResults': (c, step, value, nth) {
    RefusedResults.refusing = value as bool;
    _log('CLOUDSTORE results from the server '
        '${RefusedResults.refusing ? 'are refused by the store from now on' : 'are kept again'}; '
        '${RefusedResults.refused} refused so far');
  },
  'storeReleaseReads': (c, step, value, nth) {
    final waiting = HeldReads.waiting;
    HeldReads.release();
    _log('CLOUDSTORE reads released: $waiting waiting live results go in, '
        'in the order they arrived');
  },
  'expectSendingStopped': (c, step, value, nth) async {
    _logCloudStore([await _cloudStore.sendingStopped(c, value as String)]);
  },
  'storeHeldForLostAccess': (c, step, value, nth) async {
    _logCloudStore([
      await _cloudStore.heldForLostAccess(
        c,
        entries: (step['entries'] as num?)?.toInt(),
      ),
    ]);
  },
  'storeNothingQueued': (c, step, value, nth) async {
    _logCloudStore([await _cloudStore.nothingQueued(c)]);
  },
  'deleteStoredCloudFolder': (c, step, value, nth) async {
    final folder = await folderHolding(c, storedCloudStrategy(c));
    _logCloudStore(await _cloudStore.beforeDeleting(c, folder));
    _log(await deleteCloudFolder(c, folder));
  },
  'deleteCloudFolder': (c, step, value, nth) async {
    if (!_checked) {
      _logCloudStore(await _cloudStore.beforeDeleting(c, value as String));
    }
    _log(await deleteCloudFolder(c, value as String));
  },
  'expectShownPage': (c, step, value, nth) {
    _log(expectShownPage(c, value as int));
  },
  'expectServerPages': (c, step, value, nth) async {
    _log(
      await expectServerPages(
        c,
        value as String,
        pages: ((step['pages'] ?? 1) as num).toInt(),
      ),
    );
  },
  'storeMove': (c, step, value, nth) async {
    final by = step['by'] as List;
    _log(
      await storeMove(
        c,
        value as String,
        ((by[0] as num).toDouble(), (by[1] as num).toDouble()),
        startingWith: step['startingWith'] == true,
        merge: step['merge'] == true,
      ),
    );
  },
  'storeMayLag': (c, step, value, nth) {
    final lag = (row: value as String, why: step['why'] as String);
    _cloudStore.lagging.add(lag);
    _log(
      'CLOUDSTORE item ${lag.row} may be at an older revision in the store '
      'than on the server at the end: ${lag.why}',
    );
  },
  'storeExpect': (c, step, value, nth) async {
    if (value == 'nothing') {
      _cloudStore.onlyLooks = true;
      return;
    }
    final expected = await expectStrategy(
      c,
      value as Object,
      Duration(seconds: ((step['within'] ?? 60) as num).toInt()),
    );
    _cloudStore.expected.add(expected);
    _log(
      'CLOUDSTORE the store holds ${expected.id} "${expected.name}", and '
      'must still hold it, equal to the server\'s copy, at the end',
    );
  },
  'expectOldQueueEmpty': (c, step, value, nth) {
    _log(expectOldQueueEmpty(c));
  },
  'expectOpenPath': (c, step, value, nth) {
    _log(expectOpenPath(c, value as String));
  },
  'waitOldWorkMoved': (c, step, value, nth) async {
    _log(await waitOldWorkMoved(c, (value as num).toInt()));
  },
  'expectOldOutboxEmpty': (c, step, value, nth) {
    _log(expectOldOutboxEmpty(c));
  },
  'expectChipTellsServer': (c, step, value, nth) async {
    _log(await expectChipTellsServer(
        c, shownSyncTooltip(), _cloudStore.lagging));
  },
  'expectServerUnchanged': (c, step, value, nth) async {
    _log(await expectServerUnchanged(c, value as String));
  },
  'expectCanvasIsTheStores': (c, step, value, nth) async {
    _log(await expectCanvasIsTheStores(c));
  },
  'expectStoreEditable': (c, step, value, nth) {
    _log(expectStoreEditable(c));
  },
  'expectStoreViewOnly': (c, step, value, nth) {
    _log(expectStoreViewOnly(c));
  },
  'waitCanvasInStore': (c, step, value, nth) async {
    _log(
      await waitCanvasInStore(c, Duration(seconds: (value as num).toInt())),
    );
  },
  'expectCanvasHeld': (c, step, value, nth) async {
    _log(await expectCanvasHeld(
      c,
      Duration(seconds: ((step['seconds'] ?? 0) as num).toInt()),
    ));
  },
  'waitStoreItemAhead': (c, step, value, nth) async {
    _log(await waitStoreItemAhead(
      c,
      _itemId(value as String),
      Duration(seconds: ((step['seconds'] ?? 60) as num).toInt()),
    ));
  },
  'expectUploadsQueued': (c, step, value, nth) async {
    _log(await expectUploadsQueued(
      c,
      (value as num).toInt(),
      Duration(seconds: ((step['seconds'] ?? 0) as num).toInt()),
    ));
  },
  'expectPicturesServed': (c, step, value, nth) async {
    _log(await expectPicturesServed(
      c,
      drawn: step['drawn'] == true,
      within: Duration(seconds: ((step['seconds'] ?? 120) as num).toInt()),
    ));
  },
  'storeAdd': (c, step, value, nth) async {
    final at = step['at'] as List;
    _log(
      await storeAdd(
        c,
        value as String,
        kind: step['kind'] as String,
        at: ((at[0] as num).toDouble(), (at[1] as num).toDouble()),
        page: ((step['page'] ?? 0) as num).toInt(),
      ),
    );
  },
  'storeDelete': (c, step, value, nth) async {
    _log(await storeDelete(c, value as String));
  },
  'storeSetField': (c, step, value, nth) async {
    _log(
      await storeSetField(
        c,
        value as String,
        step['field'] as String,
        step['to'],
      ),
    );
  },
  'storeRenamePage': (c, step, value, nth) async {
    _log(await storeRenamePage(
      c,
      ((step['page'] ?? 0) as num).toInt(),
      value as String,
    ));
  },
  'storeCopiesOf': (c, step, value, nth) async {
    _log(await storeCopiesOf(
      c,
      value as String,
      pageName: step['page'] as String,
      server: step['server'] == true,
      remember: step['remember'] as String?,
      expect: step['expect'] as String?,
    ));
  },
  'storeExpectPageOrder': (c, step, value, nth) async {
    _log(await storeExpectPageOrder(
      c,
      [for (final name in value as List) name as String],
      Duration(seconds: ((step['seconds'] ?? 30) as num).toInt()),
    ));
  },
  'storeExpectStrategyName': (c, step, value, nth) async {
    _log(await storeExpectStrategyName(
      c,
      value as String,
      within: Duration(seconds: ((step['seconds'] ?? 30) as num).toInt()),
    ));
  },
  'storeExpectEveryPage': (c, step, value, nth) async {
    _log(await storeExpectEveryPage(
      c,
      attack: step['attack'] as bool?,
      neutral: step['neutral'] as bool?,
      sameSizes: step['sameSizes'] == true,
      within: Duration(seconds: ((step['seconds'] ?? 30) as num).toInt()),
    ));
  },
  'storeExpectMapTheme': (c, step, value, nth) async {
    _log(await storeExpectMapTheme(
      c,
      value as String,
      theme: step['theme'] as String?,
      within: Duration(seconds: ((step['seconds'] ?? 30) as num).toInt()),
    ));
  },
  'storeWaitCopy': (c, step, value, nth) async {
    _log(await storeWaitCopy(
      c,
      _itemId(value as String),
      ((step['page'] ?? 1) as num).toInt(),
      since: _marks[step['since'] as String]!,
      within: Duration(seconds: ((step['seconds'] ?? 10) as num).toInt()),
    ));
  },
  'storeExpectPage': (c, step, value, nth) async {
    _log(await storeExpectPage(
      c,
      ((value ?? 0) as num).toInt(),
      name: step['name'] as String?,
      attack: step['attack'] as bool?,
    ));
  },
  'waitRefusedChangeSettled': (c, step, value, nth) async {
    _log(await waitRefusedChangeSettled(
      c,
      Duration(seconds: (value as num).toInt()),
      undone: ((step['undone'] ?? 0) as num).toInt(),
      refused: step['refused'] == true,
    ));
  },
  'storeAddPage': (c, step, value, nth) async {
    _log(await storeAddPage(c, name: value is String ? value : null));
  },
  'storeExpectNoReadOfDeletedPage': (c, step, value, nth) {
    _log(storeExpectNoReadOfDeletedPage(c));
  },
  'storeDeletePage': (c, step, value, nth) async {
    if (value is! int || value < 0) {
      throw StateError(
        'storeDeletePage takes a page number counting from 0, not $value',
      );
    }
    _log(await storeDeletePage(c, value));
  },
  'storeDiscardUnreadable': (c, step, value, nth) async {
    _log(await storeDiscardUnreadable(c));
  },
  'waitStoreSent': (c, step, value, nth) async {
    final within = Duration(seconds: (value as num).toInt());
    final until = DateTime.now().add(within);
    while (true) {
      try {
        _log(
          await waitStoreSent(
            c,
            until.difference(DateTime.now()),
            landedMayWait: step['landed'] == 'may wait',
          ),
        );
        break;
      } on StateError {
        if (!_cloudStore.recoversStops ||
            c.read(libraryStoreStoppedProvider) == null ||
            DateTime.now().isAfter(until)) {
          rethrow;
        }
        _log('STORE waiting for saving to be recovered before waiting for '
            'the send');
        await _waitFor(
          () => c.read(libraryStoreStoppedProvider) == null,
          until.difference(DateTime.now()).inSeconds,
        );
      }
    }
  },
  'expectStoreNeedsYou': (c, step, value, nth) async {
    (await storeNeedsYou(c)).forEach(_log);
  },
  'storeRestorePage': (c, step, value, nth) async {
    _log(await storeRestorePage(c));
  },
  'storeKeepMine': (c, step, value, nth) async {
    (await storeKeepMine(c)).forEach(_log);
  },
  'storeUseCloud': (c, step, value, nth) async {
    _log(await storeUseCloud(c, value as String));
  },
  'storeSyncState': (c, step, value, nth) async {
    (await storeSyncStates(c)).forEach(_log);
  },
  'storeResultsDropped': (c, step, value, nth) {
    _log(storeResultsDropped(c));
  },
  'storeAnswerLostAndResent': (c, step, value, nth) {
    storeAnswerLostAndResent(c).forEach(_log);
  },
  'storeResentAsApplied': (c, step, value, nth) {
    _log(storeResentAsApplied(c));
  },
  'storeSessionOpenings': (c, step, value, nth) {
    storeSessionOpenings(
      c,
      stampExpected: step['byStamp'] == 'expected',
    ).forEach(_log);
  },
  'storeQueueRecord': (c, step, value, nth) async {
    (await storeQueueRecords(c)).forEach(_log);
  },
  'waitStoreHeld': (c, step, value, nth) async {
    _log(
      await waitStoreHeld(
        c,
        Duration(seconds: (value as num).toInt()),
        bySender: step['answer'] == 'sender',
      ),
    );
  },
  'waitStoreSending': (c, step, value, nth) async {
    _log(
      await waitStoreSending(c, Duration(seconds: (value as num).toInt())),
    );
  },
  'expectStoreWait': (c, step, value, nth) async {
    final wanted = value as String;
    String shown() =>
        storeCoverOf(c.read(libraryStoreProvider))?.wait.name ?? 'none';
    try {
      await _waitFor(
        () => shown() == wanted,
        (step['seconds'] ?? 0) as num,
      );
    } on TimeoutException {
      throw StateError('the store shows ${shown()}, not $wanted');
    }
    _log('STOREWAIT $wanted');
  },
  'expectPageListRefusedNaming': (c, step, value, nth) async {
    _log(await pageListRefusal(c, value as String));
  },
  'expectBatchRefusedNaming': (c, step, value, nth) async {
    _log(
      await batchRefusal(
        c,
        value as String,
        readsAccountMismatch: step['readsAccountMismatch'] as bool,
      ),
    );
  },
  'sendRow': (c, step, value, nth) async {
    final id = value as String;
    final kind = step['kind'] as String;
    final pageId = c.read(strategyPageSessionProvider).activePageId!;
    final payload = {
      ...cloudElementPayload(kind: kind, data: {
        ...(step['data'] as Map).cast<String, dynamic>(),
        'id': id,
        'elementType': kind,
      }),
      if (step['version'] case final num version) 'payloadVersion': version,
    };
    final existing = c
        .read(remoteEditorSnapshotProvider)
        .valueOrNull
        ?.activePage
        ?.elements
        .where((row) => row.publicId == id && !row.deleted)
        .firstOrNull;
    final answers = await c.read(convexStrategyRepositoryProvider).applyBatch(
      strategyPublicId: c.read(strategyProvider).strategyId!,
      clientId: 'drive-another-build-$id',
      ops: [
        if (existing == null)
          ElementAddOp(
            opId: const Uuid().v4(),
            elementPublicId: id,
            pagePublicId: pageId,
            payload: decodeElementPayload(payload),
            sortIndex: 1000,
          )
        else
          ElementPatchOp(
            opId: const Uuid().v4(),
            elementPublicId: id,
            pagePublicId: pageId,
            expectedElementRevision: existing.revision,
            payload: decodeElementPayload(payload),
          ),
      ],
    );
    if (!answers.single.isAck) {
      throw StateError('the server refused $value: ${answers.single}');
    }
  },
  'expectRow': (c, step, value, nth) async {
    final id = value as String;
    final copy = step['copy'] == true;
    final version = step['version'] as num?;
    RemoteElement? row() => c
        .read(remoteEditorSnapshotProvider)
        .valueOrNull
        ?.activePage
        ?.elements
        .where(
          (row) =>
              !row.deleted &&
              (copy
                  ? row.publicId != id && pageCopyRoot(row.publicId) == id
                  : row.publicId == id),
        )
        .firstOrNull;
    bool held() =>
        row() != null &&
        (version == null || row()!.payload['payloadVersion'] == version);
    final gone = step['gone'] == true;
    try {
      await _waitFor(() => held() != gone, 30);
    } on TimeoutException {
      throw StateError(
        gone
            ? 'the server still holds $value'
            : 'the server does not hold $value as asked: ${row()?.payload}',
      );
    }
    _log('ROW $value ${copy ? 'copy ' : ''}${row()?.publicId} '
        'version=${row()?.payload['payloadVersion']} '
        '${held() ? 'held' : 'gone'}');
  },
};
