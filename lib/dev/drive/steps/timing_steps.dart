part of '../drive.dart';

final Map<String, _StepHandler> _timingSteps = {
  'cloudOpenTime': (c, step, value, nth) async {
    await _cloudOpenTime(step);
  },
  'cloudSwitchTime': (c, step, value, nth) async {
    await _cloudSwitchTime(value as int);
  },
  'openFirstFrame': (c, step, value, nth) async {
    await _openFirstFrame(step);
  },
  'raceLeave': (c, step, value, nth) async {
    await _raceLeave(step);
  },
  'liveHandOffCost': (c, step, value, nth) async {
    final shown =
        c.read(remoteEditorSnapshotProvider).valueOrNull?.activePage;
    final strategy =
        c.read(remoteEditorSnapshotProvider.notifier).activeStrategyPublicId;
    final sender = c.read(cloudSenderProvider);
    if (shown == null || strategy == null || shown.elements.isEmpty) {
      throw StateError('liveHandOffCost needs a cloud page with items open');
    }
    if (sender == null) {
      throw StateError('liveHandOffCost needs --cloud-store send');
    }
    final runs = (value as num).toInt();
    final page = shown.page.publicId;
    const point = ResultPoint(client: 1, connection: 1, snapshot: 1);
    final changed = shown.elements.first;
    final edit = LivePageAnswer(
      RemotePageSnapshot(
        page: shown.page,
        content: shown.content,
        elements: [
          RemoteElement(
            publicId: changed.publicId,
            strategyPublicId: changed.strategyPublicId,
            pagePublicId: changed.pagePublicId,
            elementType: changed.elementType,
            payload: changed.payload,
            sortIndex: changed.sortIndex,
            revision: changed.revision + 1,
            deleted: changed.deleted,
            createdAt: changed.createdAt,
          ),
          ...shown.elements.skip(1),
        ],
        lineups: shown.lineups,
        assetsById: shown.assetsById,
      ),
      pagePublicId: page,
      point: point,
    );
    final first = LivePageAnswer(shown, pagePublicId: page, point: point);
    String ms(num micros) => (micros / 1000).toStringAsFixed(2);
    String median(List<int> each) {
      each.sort();
      return ms((each[(runs - 1) ~/ 2] + each[runs ~/ 2]) / 2);
    }

    final seeding = Stopwatch()..start();
    final heldOnPage = await sender.store.heldOnPage(strategy, page);
    final read = seeding.elapsedMicroseconds;
    final held = DecodedRows.of(heldOnPage);
    seeding.stop();
    _log(
      'HANDOFF seeding a watch\'s index once, ${shown.elements.length} '
      'items, ${heldOnPage.elements.length} held: '
      '${ms(seeding.elapsedMicroseconds)} ms '
      '(reading what the store holds ${ms(read)} ms)',
    );
    void timed(
      String what,
      LivePageAnswer answer,
      DecodedRows Function() rows,
      int decodes,
    ) {
      final micros = <int>[];
      var decoded = 0;
      for (var run = 0; run <= runs; run++) {
        final index = rows();
        final watch = Stopwatch()..start();
        final converted =
            livePageOutcome(answer, canRead: appCanRead, held: index);
        watch.stop();
        decoded = converted.decoded;
        if (converted.outcome is! StoreReadAnswered) {
          throw StateError('liveHandOffCost: the page did not convert: '
              '${converted.outcome}');
        }
        if (decoded != decodes) {
          throw StateError('liveHandOffCost: the $what decoded $decoded '
              'rows, not $decodes');
        }
        if (run > 0) micros.add(watch.elapsedMicroseconds);
      }
      _log(
        'HANDOFF $what, ${shown.elements.length} items, $decoded decoded, '
        '$runs runs: median ${median(micros)} ms, fastest '
        '${ms(micros.first)} ms, slowest ${ms(micros.last)} ms',
      );
    }

    timed('edit answer', edit, () => held, 1);
    timed(
      'first answer',
      first,
      DecodedRows.new,
      shown.elements.length + shown.lineups.length,
    );
  },
  'editToSaved': (c, step, value, nth) async {
    (await editToSavedLines(
      c,
      runs: value as int,
      edit: TimedEdit.values.byName((step['edit'] ?? 'addAgent') as String),
    ))
        .forEach(_log);
  },
  'backupTime': (c, step, value, nth) async {
    final times = <Duration>[];
    var bytes = 0;
    final picker = FilePicker.platform;
    for (var run = 0; run < (value as int); run++) {
      final into = await Directory.systemTemp.createTemp('icarus-backup-');
      try {
        FilePicker.platform = _FakeSaver(into.path, 'backup.zip');
        final clock = Stopwatch()..start();
        await StrategyImportExportService(c).exportLibrary();
        times.add(clock.elapsed);
        bytes = File('${into.path}${Platform.pathSeparator}backup.zip')
            .lengthSync();
      } finally {
        FilePicker.platform = picker;
        await into.delete(recursive: true);
      }
    }
    _log(backupLine(times, bytes));
  },
  'keysInARow': (c, step, value, nth) async {
    await _expectKeyFocus();
    final gap =
        Duration(milliseconds: ((step['gapMs'] ?? 10) as num).toInt());
    final combos = value as List;
    final pageAtFirstKey = c.read(strategyPageSessionProvider).activePageId;
    for (final (index, combo) in combos.indexed) {
      if (index > 0) await Future<void>.delayed(gap);
      final session = c.read(strategyPageSessionProvider);
      final phase = c.read(transitionProvider).phase;
      _log('KEYS ${(combo as List).join('+')} on page '
          '${session.activePageId}, transition ${phase.name}, '
          '${session.isApplyingPage ? 'applying' : 'not applying'}');
      final last = index == combos.length - 1;
      if (last &&
          step['lastWhileSwitching'] == true &&
          (phase != PageTransitionPhase.preparing ||
              session.activePageId != pageAtFirstKey)) {
        _failedSteps++;
        _log('FAIL keysInARow: the last key landed on page '
            '${session.activePageId} with the transition ${phase.name}, '
            'not while the switch from $pageAtFirstKey was under way');
      }
      _press(combo.cast<String>());
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await _frames();
  },
  'pageSwitchWindow': (c, step, value, nth) async {
    final pages = c.read(strategyPageSessionProvider).availablePageIds;
    final session = c.read(strategyPageSessionProvider.notifier);
    final times = <Duration>[];
    for (var run = 0; run < (value as int); run++) {
      final from = c.read(strategyPageSessionProvider).activePageId;
      final to = pages.firstWhere((page) => page != from);
      final clock = Stopwatch()..start();
      await session.setActivePage(to);
      times.add(clock.elapsed);
      await _frames();
    }
    _log(switchWindowLine(
      times,
      items: c.read(agentProvider).length +
          c.read(abilityProvider).length +
          c.read(drawingProvider).elements.length +
          c.read(textProvider).length +
          c.read(placedImageProvider).images.length +
          c.read(utilityProvider).length,
    ));
  },
  'pageTakeCost': (c, step, value, nth) async {
    final budget = step['budget'] as Map<String, dynamic>?;
    (await _storeLines(pageTakeCost(
      items: value as int,
      changed: (step['changed'] ?? 1) as int,
      runs: (step['runs'] ?? 51) as int,
      budget: budget == null
          ? null
          : PageTakeBudget(
              longestStepMs: budget['longestStepMs'] as num,
              recordMs: budget['recordMs'] as num,
            ),
    )))
        .forEach(_log);
  },
};

Future<void> _cloudOpenTime(Map<String, dynamic> step) async {
  final c = appProviderContainer;
  final strategies = c.read(strategyProvider.notifier);
  final listing = c.listen(cloudStrategiesProvider, (_, __) {});
  String? idOf(String name) =>
      (c.read(cloudStrategiesProvider).valueOrNull ?? const [])
          .where((entry) => entry.strategy.name == name)
          .firstOrNull
          ?.strategy
          .id;
  final openedName = step['cloudOpenTime'] as String;
  final leftName = step['from'] as String;
  await _waitFor(() => idOf(openedName) != null && idOf(leftName) != null, 30);
  final opened = idOf(openedName)!;
  final left = idOf(leftName)!;
  listing.close();
  Future<void> openAndSettle(String id) async {
    switch (
        await strategies.openCloud(id, asked: strategies.askedByTheUserNow())) {
      case Changed():
        break;
      case GaveWay():
        throw StateError('$id did not open');
    }
    await _waitFor(
      () => !c.read(strategyPageSessionProvider).isApplyingPage,
      60,
    );
    await _frames();
  }

  final pages = (step['pages'] ?? 1) as int;
  final items = (step['items'] ?? 0) as int;
  if (items > 0) {
    await openAndSettle(opened);
    for (var page = 0; page < pages; page++) {
      if (page > 0) await _run({'addPage': true});
      await _waitFor(
        () => c.read(currentStrategyCapabilitiesProvider).canEditPages,
        60,
      );
      await _run({'fillPage': items});
    }
    await _waitFor(_settled, 180);
  }
  final runs = (step['runs'] ?? 20) as int;
  final restAt = _point(step, 'restAt');
  String ms(int micros) => (micros / 1000).toStringAsFixed(1);
  final shownAfter = <int>[];
  final reads = <int>[];
  for (var run = 1; run <= runs; run++) {
    await openAndSettle(opened);
    await openAndSettle(left);
    final clock = Stopwatch();
    int? swapped;
    int? shownAt;
    final subscriptions = [
      c.listen(
        strategyProvider.select((state) => state.strategyId),
        (_, id) {
          if (id == opened) swapped ??= clock.elapsedMicroseconds;
        },
      ),
      c.listen(canvasShowsProvider, (_, now) {
        if (now case ShowsPage(:final strategyId) when strategyId == opened) {
          shownAt ??= clock.elapsedMicroseconds;
        }
      }),
    ];
    clock.start();
    _pressMouse(restAt, buttons: kBackMouseButton);
    await _waitFor(() => swapped != null && shownAt != null, 60);
    final shown = shownAt!;
    for (final subscription in subscriptions) {
      subscription.close();
    }
    shownAfter.add(shown);
    reads.add(swapped!);
    _log('CLOUDOPEN run $run: $openedName read ${ms(swapped!)} ms after the '
        'back button, its page shown after ${ms(shown)} ms');
    await _frames();
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  shownAfter.sort();
  reads.sort();
  String spread(List<int> values) =>
      'median ${ms(values[values.length ~/ 2])} ms, worst ${ms(values.last)} ms';
  final measuredPages =
      c.read(strategyPageSessionProvider).availablePageIds.length;
  final onShownPage = c.read(agentProvider).length +
      c.read(abilityProvider).length +
      c.read(drawingProvider).elements.length +
      c.read(textProvider).length +
      c.read(placedImageProvider).images.length +
      c.read(utilityProvider).length;
  _log('CLOUDOPEN summary $openedName ($measuredPages pages, $onShownPage '
      'items on the page shown): '
      '$runs runs; back button to the read done ${spread(reads)}; to its '
      'page shown ${spread(shownAfter)}');
}

var _switchFramesWatched = false;
void Function(int frame)? _switchFrameStarted;

Future<void> _cloudSwitchTime(int runs) async {
  final c = appProviderContainer;
  final strategyId = c.read(strategyProvider).strategyId;
  final pages = c.read(strategyPageSessionProvider).availablePageIds;
  if (strategyId == null || pages.length < 2) {
    throw StateError('cloudSwitchTime needs a strategy of two pages open');
  }
  String ms(int micros) => (micros / 1000).toStringAsFixed(1);
  String page(String? id) =>
      id == null ? 'none' : 'page ${pages.indexOf(id) + 1}';
  final timings = <int, ui.FrameTiming>{};
  void heard(List<ui.FrameTiming> frames) {
    for (final frame in frames) {
      timings[frame.frameNumber] = frame;
    }
  }

  SchedulerBinding.instance.addTimingsCallback(heard);
  if (!_switchFramesWatched) {
    _switchFramesWatched = true;
    SchedulerBinding.instance.addPersistentFrameCallback((_) =>
        _switchFrameStarted?.call(SchedulerBinding
            .instance.platformDispatcher.frameData.frameNumber));
  }
  final changed = <int>[];
  final changedDrawn = <int>[];
  final shown = <int>[];
  final shownDrawn = <int>[];
  final details = <(List<(int, String)>, List<(int, int)>, int)>[];
  for (var run = 1; run <= runs; run++) {
    await _waitFor(
      () =>
          c.read(transitionProvider).phase == PageTransitionPhase.idle &&
          !c.read(strategyPageSessionProvider).isApplyingPage,
      30,
    );
    await _expectKeyFocus();
    final from = c.read(strategyPageSessionProvider).activePageId;
    if (from != pages[0] && from != pages[1]) {
      throw StateError('cloudSwitchTime switches between pages 1 and 2, and '
          'the editor is on ${page(from)}');
    }
    final to = from == pages[0] ? pages[1] : pages[0];
    final clock = Stopwatch();
    final pictureChanged = Completer<int>();
    final targetShown = Completer<int>();
    final events = <(int, String)>[];
    final frames = <(int, int)>[];
    void event(String what) => events.add((clock.elapsedMicroseconds, what));
    void note(Completer<int> moment) {
      if (!moment.isCompleted) moment.complete(clock.elapsedMicroseconds);
    }

    bool showsTarget() =>
        c.read(canvasShowsProvider.notifier).shows(strategyId, to);
    HeldPageWatch.told = (what, watched) => event('watch of ${page(watched)} '
        '$what');
    _switchFrameStarted = (frame) {
      if (!pictureChanged.isCompleted || !targetShown.isCompleted) {
        frames.add((clock.elapsedMicroseconds, frame));
      }
    };
    final subscriptions = [
      c.listen(transitionProvider.select((state) => state.phase), (_, now) {
        event('transition ${now.name}');
        final state = c.read(transitionProvider);
        if (now == PageTransitionPhase.animating && state.targetPageId == to ||
            now == PageTransitionPhase.idle && showsTarget()) {
          note(pictureChanged);
        }
      }),
      c.listen(canvasShowsProvider, (_, __) {
        event('canvas shows '
            '${page(c.read(canvasShowsProvider.notifier).pageShownOf(strategyId))}');
        if (!showsTarget()) return;
        note(targetShown);
        if (c.read(transitionProvider).phase == PageTransitionPhase.idle) {
          note(pictureChanged);
        }
      }),
      c.listen(
        remoteEditorSnapshotProvider
            .select((state) => state.valueOrNull?.activePage),
        (before, now) {
          final sameRows = before != null &&
              now != null &&
              _pageRowsOf(before) == _pageRowsOf(now);
          event('server copy of ${page(now?.page.publicId)} set, '
              '${sameRows ? 'the same revisions and rows as before' : 'changed from ${before == null ? 'none' : '${page(before.page.publicId)} ${_pageRowsOf(before)}'} to ${now == null ? 'none' : _pageRowsOf(now)}'}');
        },
      ),
      c.listen(
        strategyPageSessionProvider.select((state) => state.isApplyingPage),
        (_, now) => event(now ? 'session applying a page' : 'session applied'),
      ),
      c.listen(agentProvider, (_, __) => event('canvas agents replaced')),
    ];
    Future<int> drawnAfter(Future<int> moment) async {
      await moment;
      await WidgetsBinding.instance.endOfFrame;
      return clock.elapsedMicroseconds;
    }

    clock.start();
    _press([from == pages[0] ? 'keyD' : 'keyA']);
    final drawn = await Future.wait([
      drawnAfter(pictureChanged.future),
      drawnAfter(targetShown.future),
    ]).timeout(const Duration(seconds: 30));
    changed.add(await pictureChanged.future);
    changedDrawn.add(drawn[0]);
    shown.add(await targetShown.future);
    shownDrawn.add(drawn[1]);
    _log('CLOUDSWITCH run $run: ${page(to)} ($to); the '
        'picture changed ${ms(changed.last)} ms after the key, drawn by '
        '${ms(changedDrawn.last)} ms; the page on the canvas after '
        '${ms(shown.last)} ms, drawn by ${ms(shownDrawn.last)} ms');
    await Future<void>.delayed(const Duration(seconds: 1));
    for (final subscription in subscriptions) {
      subscription.close();
    }
    HeldPageWatch.told = null;
    _switchFrameStarted = null;
    details.add((events, frames, shown.last));
  }
  await Future<void>.delayed(const Duration(seconds: 2));
  SchedulerBinding.instance.removeTimingsCallback(heard);
  String frameWords((int, int) frame) {
    final (at, number) = frame;
    final timing = timings[number];
    return timing == null
        ? 'frame $number from ${ms(at)} ms, not timed'
        : 'frame $number from ${ms(at)} ms: build '
            '${ms(timing.buildDuration.inMicroseconds)} ms, raster '
            '${ms(timing.rasterDuration.inMicroseconds)} ms';
  }

  final swapBuilds = <int>[];
  final swapRasters = <int>[];
  for (final (index, (events, frames, swappedAt)) in details.indexed) {
    _log('CLOUDSWITCHDETAIL run ${index + 1}: ${[
      for (final (at, what) in events) '${ms(at)} $what',
    ].join('; ')} | ${frames.map(frameWords).join('; ')}');
    final swapFrame =
        frames.where((frame) => frame.$1 >= swappedAt).firstOrNull;
    if (swapFrame case (final startedAt, final number)
        when timings[number] != null) {
      final timing = timings[number]!;
      swapBuilds.add(timing.buildDuration.inMicroseconds);
      swapRasters.add(timing.rasterDuration.inMicroseconds);
      final next = frames.where((frame) => frame.$1 > startedAt).firstOrNull;
      _log('CLOUDSWITCHFRAME run ${index + 1}: the page reached the canvas at '
          '${ms(swappedAt)} ms; the first frame after it, $number, from '
          '${ms(startedAt)} ms, build ${ms(timing.buildDuration.inMicroseconds)} '
          'ms, raster ${ms(timing.rasterDuration.inMicroseconds)} ms; between '
          'the swap and the next frame${next == null ? '' : ' (from ${ms(next.$1)} ms)'}: ${[
        for (final (at, what) in events)
          if (at >= swappedAt && (next == null || at < next.$1))
            '${ms(at)} $what',
      ].join('; ')}');
    }
  }
  String spread(List<int> values) {
    if (values.isEmpty) return 'none timed';
    final sorted = [...values]..sort();
    return 'median ${ms(sorted[sorted.length ~/ 2])} ms, '
        'worst ${ms(sorted.last)} ms';
  }

  _log('CLOUDSWITCH summary $runs switches between two pages'
      '${HeldPageWatch.endDelay > Duration.zero ? ', each page watch ending '
          '${HeldPageWatch.endDelay.inMilliseconds} ms late' : ''}: key to the '
      'picture changing ${spread(changed)}, drawn ${spread(changedDrawn)}; '
      'key to the page on the canvas ${spread(shown)}, drawn '
      '${spread(shownDrawn)}; the first frame after the page reached the '
      'canvas: build ${spread(swapBuilds)}, raster ${spread(swapRasters)}');
}

String _pageRowsOf(RemotePageSnapshot snapshot) =>
    'page r${snapshot.page.revision} content r${snapshot.content.revision} '
    '${snapshot.elements.length} elements ${[
      for (final row in snapshot.elements)
        '${row.publicId}@${row.revision}${row.deleted ? 'x' : ''}',
    ].join(',')} ${snapshot.lineups.length} lineups ${[
      for (final row in snapshot.lineups)
        '${row.publicId}@${row.revision}${row.deleted ? 'x' : ''}',
    ].join(',')}';

int _markersOn(StrategyPage page) =>
    page.agentData.length + page.abilityData.length;

int _itemsIn(StrategyData strategy) => [
      for (final page in strategy.pages)
        page.agentData.length +
            page.abilityData.length +
            page.drawingData.length +
            page.textData.length +
            page.imageData.length +
            page.utilityData.length,
    ].fold(0, (sum, items) => sum + items);

StrategyPage _firstPageOf(StrategyData strategy) => ([
      ...strategy.pages,
    ]..sort((a, b) => a.sortIndex.compareTo(b.sortIndex)))
        .first;

Future<List<StrategyData>> _everyStrategy() async => [
      for (final listed in [...LocalLibraryView().strategies.value])
        if (await const LocalLibrary().readStrategy(listed.id)
            case final strategy?)
          strategy,
    ];

Future<void> _openFirstFrame(Map<String, dynamic> step) async {
  final c = appProviderContainer;
  final pick = step['openFirstFrame'] as String;
  final runs = (step['runs'] ?? 10) as int;
  final every = await _everyStrategy();
  final openable = [
    for (final strategy in every)
      if (strategy.pages.isNotEmpty && _markersOn(_firstPageOf(strategy)) > 0)
        strategy,
  ]..sort((a, b) => _itemsIn(a).compareTo(_itemsIn(b)));
  final names = {for (final strategy in openable) strategy.name: 0};
  for (final strategy in openable) {
    names[strategy.name] = names[strategy.name]! + 1;
  }
  final unique = [
    for (final strategy in openable)
      if (names[strategy.name] == 1) strategy,
  ];
  if (unique.isEmpty) throw StateError('no strategy to open');
  final target = switch (pick) {
    'largest' => unique.last,
    'median' => unique[unique.length ~/ 2],
    _ => unique.firstWhere((strategy) => strategy.name == pick),
  };
  final others = [
    for (final strategy in every)
      if (strategy.pages.isNotEmpty && strategy.id != target.id) strategy,
  ]..sort((a, b) => _itemsIn(a).compareTo(_itemsIn(b)));
  final ahead = switch (step['ahead']) {
    null => null,
    _ when others.isEmpty =>
      throw StateError('no other strategy to open ahead of ${target.name}'),
    'median' => others[others.length ~/ 2],
    final String name => others.firstWhere((strategy) => strategy.name == name),
    _ => throw StateError('ahead names a strategy or median'),
  };
  final firstPage = _firstPageOf(target);
  final markers = _markersOn(firstPage);
  final label = '$pick (${target.pages.length} pages, '
      '${_itemsIn(target)} items, $markers markers on the first page)';
  String ms(int micros) => (micros / 1000).toStringAsFixed(1);

  final timings = <int, FrameTiming>{};
  void heard(List<FrameTiming> frames) {
    for (final frame in frames) {
      timings[frame.frameNumber] = frame;
    }
  }

  SchedulerBinding.instance.addTimingsCallback(heard);
  final clock = Stopwatch();
  var watching = false;
  int? submittedAt;
  int? frameNumber;
  bool shown() {
    final session = c.read(strategyPageSessionProvider);
    return c.read(strategyProvider).strategyId == target.id &&
        session.activePageId == firstPage.id &&
        !session.isApplyingPage &&
        mouseNavigationRouteObserver.topRoute?.settings.name ==
            Routes.strategyView &&
        c.read(agentProvider).length + c.read(abilityProvider).length ==
            markers;
  }

  SchedulerBinding.instance.addPersistentFrameCallback((_) {
    if (!watching || frameNumber != null || !shown()) return;
    frameNumber =
        SchedulerBinding.instance.platformDispatcher.frameData.frameNumber;
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => submittedAt = clock.elapsedMicroseconds,
    );
  });

  final built = <int>[];
  final painted = <int>[];
  for (var run = 1; run <= runs; run++) {
    if (c.read(strategyProvider).strategyId != null) {
      final strategies = c.read(strategyProvider.notifier);
      switch (strategies.closeStrategy(asked: strategies.askedByTheUserNow())) {
        case Changed() || GaveWay():
          break;
      }
      appNavigatorKey.currentState?.popUntil((route) => route.isFirst);
      await _seconds(1);
      await _frames();
    }
    _typeInto(target.name);
    await _waitFor(() => _countOf((w) => _isText(w, target.name)) > 0, 10);
    await Future<void>.delayed(
      step['soon'] == true
          ? const Duration(milliseconds: 250)
          : const Duration(seconds: 1),
    );
    final tile = clickableCenterOf(
      note: _log,
      (w) => _isText(w, target.name),
      what: 'the tile of ${target.name}',
    );
    final pointer = _pointer++;
    final binding = GestureBinding.instance;
    _addMouse(pointer, tile);
    binding.handlePointerEvent(
      PointerHoverEvent(
        pointer: pointer,
        kind: PointerDeviceKind.mouse,
        position: tile,
      ),
    );
    await _frames(2);
    binding.handlePointerEvent(
      PointerDownEvent(
        pointer: pointer,
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
        position: tile,
      ),
    );
    if (ahead != null) {
      final strategies = c.read(strategyProvider.notifier);
      unawaited(strategies.openLocal(ahead.id,
          asked: strategies.askedByTheUserNow()));
    }
    await Future<void>.delayed(const Duration(milliseconds: 60));
    frameNumber = null;
    submittedAt = null;
    clock
      ..reset()
      ..start();
    watching = true;
    binding.handlePointerEvent(
      PointerUpEvent(
        pointer: pointer,
        kind: PointerDeviceKind.mouse,
        position: tile,
      ),
    );
    try {
      await _waitFor(() => submittedAt != null, 30);
      await _waitFor(() => timings.containsKey(frameNumber), 5);
    } finally {
      watching = false;
    }
    final frame = timings[frameNumber]!;
    final raster = frame.timestampInMicroseconds(ui.FramePhase.rasterFinish) -
        frame.timestampInMicroseconds(ui.FramePhase.buildFinish);
    built.add(submittedAt!);
    painted.add(submittedAt! + raster);
    _log(
      'OPENFRAME run $run, $label: built ${ms(submittedAt!)} ms, painted '
      '${ms(submittedAt! + raster)} ms after the pointer-up '
      '(that frame rasterised in ${ms(raster)} ms)'
      '${ahead == null ? '' : ', an open of ${ahead.pages.length} pages and ${_itemsIn(ahead)} items started at the press'}',
    );
    await _seconds(1);
  }
  SchedulerBinding.instance.removeTimingsCallback(heard);
  String spread(List<int> values) {
    final sorted = [...values]..sort();
    return 'median ${ms(sorted[sorted.length ~/ 2])} ms, '
        'worst ${ms(sorted.last)} ms';
  }

  _log(
    'OPENFRAME summary, $label, '
    '$runs runs: painted ${spread(painted)}; built ${spread(built)}',
  );
}


Future<void> _raceLeave(Map<String, dynamic> step) async {
  final c = appProviderContainer;
  final openedName = step['raceLeave'] as String;
  final leftName = step['from'] as String;
  final pageName = step['page'] as String;
  final runs = (step['runs'] ?? 50) as int;
  final pictures = (step['unusedPictures'] ?? 20) as int;
  final undoes = step['second'] == 'undo';
  final every = await _everyStrategy();
  StrategyData named(String name) =>
      every.firstWhere((strategy) => strategy.name == name);
  final left = named(leftName);
  final opened = named(openedName);
  final firstPageId = ([...left.pages]
        ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex)))
      .first
      .id;
  Future<List<String>> agentsOnFirstPage() async => [
        for (final agent in (await const LocalLibrary().readStrategy(left.id))!
            .pages
            .firstWhere((page) => page.id == firstPageId)
            .agentData)
          agent.id,
      ];
  String ms(int micros) => (micros / 1000).toStringAsFixed(1);
  var emptied = 0;
  var editsTaken = 0;
  var openedUnsaved = 0;
  var pressedDuring = 0;
  final windows = <int>[];
  final leftAgents = <String>{};
  var mixedFrames = 0;
  var framesWatched = 0;
  var watching = false;
  SchedulerBinding.instance.addPersistentFrameCallback((_) {
    if (!watching) return;
    framesWatched++;
    if (c.read(strategyProvider).strategyId == opened.id &&
        c.read(agentProvider).any((agent) => leftAgents.contains(agent.id))) {
      mixedFrames++;
    }
  });
  for (var run = 1; run <= runs; run++) {
    final original =
        cloneStrategy((await const LocalLibrary().readStrategy(left.id))!);
    final strategies = c.read(strategyProvider.notifier);
    switch (await strategies.openLocal(left.id,
        asked: strategies.askedByTheUserNow())) {
      case Changed():
        break;
      case GaveWay() || Missing():
        throw StateError('$leftName did not open');
    }
    await _frames();
    if (undoes) {
      final moved = c.read(agentProvider).first;
      c
          .read(agentProvider.notifier)
          .updatePosition(moved.position + const Offset(30, 0), moved.id);
      await c.read(strategyProvider.notifier).forceSaveNow(left.id);
      await _frames();
    }
    final before = await agentsOnFirstPage();
    leftAgents
      ..clear()
      ..addAll([for (final agent in c.read(agentProvider)) agent.id]);
    final root = await strategyFoldersRoot();
    final images = Directory(
      path.join(strategyFolderPath(root.path, opened.id), 'images'),
    )..createSync(recursive: true);
    for (var i = 0; i < pictures; i++) {
      File(path.join(images.path, 'race-unused-$run-$i.png'))
          .writeAsBytesSync(List.filled(16384, run % 251));
    }
    final page = clickableCenterOf(
      note: _log,
      (w) => _isText(w, pageName),
      what: 'the page "$pageName"',
    );
    final switcher = _point(step, 'switcherAt');
    await _tap(switcher);
    final item = _nearest(
      clickableCentersOf((w) => _isText(w, openedName)),
      switcher,
    );
    final clock = Stopwatch();
    int? cleared;
    int? openedAt;
    int? secondClick;
    var taken = false;
    final subscriptions = [
      c.listen(agentProvider, (_, next) {
        if (next.isEmpty && cleared == null)
          cleared = clock.elapsedMicroseconds;
        if (next.isNotEmpty && c.read(strategyProvider).strategyId == left.id) {
          taken = true;
        }
      }),
      c.listen(strategyProvider.select((state) => state.strategyId), (_, next) {
        if (next == opened.id) openedAt ??= clock.elapsedMicroseconds;
      }),
    ];
    clock.start();
    watching = true;
    _click(item);
    SchedulerBinding.instance.scheduleFrame();
    await SchedulerBinding.instance.endOfFrame;
    secondClick = clock.elapsedMicroseconds;
    if (undoes) {
      _press(['controlLeft', 'keyZ']);
    } else {
      _click(page);
    }
    final settleBy = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(settleBy) &&
        !(c.read(strategyProvider).strategyId == opened.id &&
            !c.read(strategyPageSessionProvider).isApplyingPage)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await Future<void>.delayed(const Duration(seconds: 1));
    watching = false;
    final endedOn = c.read(strategyProvider).strategyId == opened.id
        ? openedName
        : c.read(strategyProvider).strategyName;
    final session = c.read(strategyPageSessionProvider);
    final unsaved = c.read(strategySaveStateProvider).unsaved;
    if (taken) editsTaken++;
    if (unsaved) openedUnsaved++;
    final during = openedAt != null && secondClick < openedAt!;
    if (undoes && during) pressedDuring++;
    await _frames();
    for (final subscription in subscriptions) {
      subscription.close();
    }
    final after = await agentsOnFirstPage();
    final lost = before.isNotEmpty && after.isEmpty;
    if (lost) emptied++;
    if (undoes || !listEquals(before, after)) {
      (await const LocalLibrary().changePages(original)).orThrow();
    }
    final window = switch ((cleared, openedAt)) {
      (final from?, final to?) => to - from,
      _ => null,
    };
    if (window != null) windows.add(window);
    _log(
        'RACE run $run: ${lost ? 'the left page was saved empty' : 'the left page kept its ${before.length} agents'}; '
        'canvas cleared ${cleared == null ? 'never' : '${ms(cleared!)} ms'} after the first click, '
        'second click ${ms(secondClick)} ms after it, '
        '$openedName published ${openedAt == null ? 'never' : '${ms(openedAt!)} ms'} after it; '
        'window ${window == null ? 'not measured' : '${ms(window)} ms'}; '
        'ended on $endedOn page ${session.activePageId}'
        '${session.isApplyingPage ? ' still applying' : ''}'
        '${undoes ? '; the undo, pressed ${during ? 'before' : 'after'} $openedName opened, was ${taken ? 'taken' : 'not taken'}, $endedOn ${unsaved ? 'marked unsaved' : 'saved'}' : ''}');
  }
  windows.sort();
  _log('RACE summary: $runs runs, the left page saved empty $emptied times; '
      'window median ${windows.isEmpty ? '-' : ms(windows[windows.length ~/ 2])} ms, '
      'worst ${windows.isEmpty ? '-' : ms(windows.last)} ms; '
      '$mixedFrames of $framesWatched frames drawn showed the left '
      'strategy\'s agents with the other strategy open'
      '${undoes ? '; the undo pressed during the open $pressedDuring of $runs runs, taken during the open $editsTaken times, the strategy opened marked unsaved $openedUnsaved times' : ''}');
  if (undoes && step.containsKey('expectTaken') && pressedDuring == 0) {
    _failedSteps++;
    _log('FAIL raceLeave: no run pressed Ctrl+Z while the open ran, so '
        'nothing was tested');
  }
  if (step['expectTaken'] case final int expected when expected != editsTaken) {
    _failedSteps++;
    _log('FAIL raceLeave: the undo was taken during the open $editsTaken '
        'times, expected $expected');
  }
  if (step['expectEmptied'] case final int expected when expected != emptied) {
    _failedSteps++;
    _log('FAIL raceLeave: the left page was saved empty $emptied times, '
        'expected $expected');
  }
}

