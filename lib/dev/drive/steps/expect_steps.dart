part of '../drive.dart';

final Map<String, _StepHandler> _expectSteps = {
  'expectActivePage': (c, step, value, nth) {
    final strategyId = c.read(strategyProvider).strategyId!;
    final pages = [
      ...const LocalLibrary().storedStrategy(strategyId)!.pages,
    ]..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
    final expected = pages[value as int].id;
    final active = c.read(strategyPageSessionProvider).activePageId;
    _log('ACTIVE page $active');
    if (active != expected) {
      _failedSteps++;
      _log('FAIL expectActivePage: the editor is on page $active, expected '
          '$expected');
    }
  },
  'storedPageHolds': (c, step, value, nth) {
    final strategyId = c.read(strategyProvider).strategyId!;
    final pages = [
      ...const LocalLibrary().storedStrategy(strategyId)!.pages,
    ]..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
    final page = pages[(step['page'] ?? 0) as int];
    final holds = [
          ...page.agentData,
          ...page.abilityData,
          ...page.textData,
          ...page.utilityData,
        ].any((item) => item.id == value) ||
        page.drawingData.any((drawing) => drawing.id == value);
    final expected = step['expect'] != false;
    _log('STORED page ${page.name} ${holds ? 'holds' : 'does not hold'} '
        '$value');
    if (holds != expected) {
      _failedSteps++;
      _log('FAIL storedPageHolds: page ${page.name} '
          '${holds ? 'holds' : 'does not hold'} $value, expected it '
          '${expected ? 'to' : 'not to'}');
    }
  },
  'rememberPage': (c, step, value, nth) {
    _rememberedPages[value as String] = _pageItems(c);
  },
  'expectPage': (c, step, value, nth) {
    final remembered = _rememberedPages[value as String];
    if (remembered == null)
      throw StateError('no page remembered as "$value"');
    final same = _pageItems(c) == remembered;
    if (step['changed'] == true && same) {
      throw StateError(
          'the page\'s items are still as they were at "$value"');
    }
    if (step['changed'] != true && !same) {
      throw StateError('the page\'s items are not as they were at "$value"');
    }
  },
  'writePositions': (c, step, value, nth) async {
    await _host.writeText(
        value as String,
        jsonEncode({
          for (final MapEntry(key: id, value: at)
              in placedPositions(c).entries)
            id: [at.dx, at.dy],
        }));
  },
  'expectPositions': (c, step, value, nth) async {
    final written = jsonDecode(await _host.readText(value as String)) as Map;
    final onPage = placedPositions(c);
    final wrong = <String>[];
    for (final MapEntry(key: id, value: at) in written.entries) {
      final expected =
          Offset((at[0] as num).toDouble(), (at[1] as num).toDouble());
      final now = onPage[id];
      if (now == null || (now - expected).distance >= 0.5) {
        wrong.add('$id: written at (${expected.dx}, ${expected.dy}), now '
            '${now == null ? 'not on the page' : '(${now.dx}, ${now.dy})'}');
      }
    }
    if (wrong.isNotEmpty) throw StateError(wrong.join('; '));
  },
  'waitPositions': (c, step, value, nth) async {
    _log(await waitPositions(
      c,
      await _host.readText(value as String),
      Duration(seconds: ((step['seconds'] ?? 20) as num).toInt()),
    ));
  },
  'expectIcaPositions': (c, step, value, nth) async {
    _log(await expectIcaPositions(
      value as String,
      await _host.readText(step['positions'] as String),
    ));
  },
  'expectOpened': (c, step, value, nth) {
    if (!listEquals(_openedLinks, (value as List).cast<String>())) {
      throw StateError('opened $_openedLinks, expected $value');
    }
  },
  'expectStrategy': (c, step, value, nth) {
    final open = c.read(strategyProvider).strategyName;
    if (open != value) {
      throw StateError('the open strategy is $open, expected $value');
    }
  },
  'expectEditing': (c, step, value, nth) {
    if (_editing() != value) {
      throw StateError(
          '${_editing() ? 'a' : 'no'} text field has the keyboard');
    }
  },
  'expectSelected': (c, step, value, nth) {
    final selected = c.read(canvasSelectionProvider).length;
    if (selected != value) {
      throw StateError('$selected selected, expected $value');
    }
  },
  'expectTopRoute': (c, step, value, nth) {
    final top = mouseNavigationRouteObserver.topRoute?.settings.name;
    if (top != value) {
      throw StateError('the top route is $top, expected $value');
    }
  },
  'expectText': (c, step, value, nth) {
    final count = _countOf(
      (widget) => widget is RichText && _isText(widget, value as String),
    );
    if (count != step['count']) {
      throw StateError('"$value" $count times, expected ${step['count']}');
    }
  },
  'expectOnMapLine': (c, step, value, nth) async {
    final id = _itemId(value as String);
    final map = c.read(mapProvider).currentMap;
    final agents = c.read(agentProvider).where((agent) => agent.id == id);
    final abilities = c.read(abilityProvider).where((a) => a.id == id);
    final dot = agents.isNotEmpty
        ? agents.single.position +
            CoordinateSystem.virtualToWorld(storedAgentAnchor)
        : abilities.single.position +
            CoordinateSystem.virtualToWorld(
              storedAbilityAnchor(
                ability: abilities.single.data.abilityData!,
                mapScale: Maps.mapScale[map] ?? 1,
              ),
            );
    final lines = await c.read(mapLinesProvider(map).future);
    final away = (lines.nearest(dot, double.infinity)! - dot).distance;
    _log('ON-LINE $id dot=${dot.dx.toStringAsFixed(2)},'
        '${dot.dy.toStringAsFixed(2)} away=${away.toStringAsFixed(3)}');
    if (away > 0.5) throw StateError('$id is $away off the nearest line');
  },
  'expectAgents': (c, step, value, nth) async {
    final agentsBy = DateTime.now().add(Duration(
        milliseconds: (((step['seconds'] ?? 0) as num) * 1000).round()));
    while (c.read(agentProvider).length != value &&
        DateTime.now().isBefore(agentsBy)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final agents = c.read(agentProvider).length;
    if (agents != value) throw StateError('$agents agents, expected $value');
  },
  'expectInView': (c, step, value, nth) {
    final canvas = _canvasLayer();
    final viewer = _renderOf<InteractiveViewer>();
    final view = viewer.localToGlobal(Offset.zero) & viewer.size;
    final outlines = <String, Rect>{};
    for (final (:item, :corners)
        in c.read(canvasItemRegistryProvider).itemsIn(canvas)) {
      final onScreen = corners.map(canvas.localToGlobal).toList();
      var drawn = Rect.fromPoints(onScreen[0], onScreen[2]);
      for (final corner in onScreen) {
        drawn = drawn.expandToInclude(Rect.fromPoints(corner, corner));
      }
      outlines[item.id] = outlines[item.id]?.expandToInclude(drawn) ?? drawn;
    }
    _log(
        'IN-VIEW view=${view.left},${view.top},${view.right},${view.bottom} ${{
      for (final MapEntry(key: id, value: drawn) in outlines.entries)
        id: '${drawn.left.toStringAsFixed(1)},'
            '${drawn.top.toStringAsFixed(1)},'
            '${drawn.right.toStringAsFixed(1)},'
            '${drawn.bottom.toStringAsFixed(1)}',
    }}');
    if (outlines.length != value) {
      throw StateError('${outlines.length} items, expected $value');
    }
    for (final MapEntry(key: id, value: drawn) in outlines.entries) {
      if (step['only'] case final String only when only != id) continue;
      if (step['middles'] == true) {
        if (!view.contains(drawn.center)) {
          throw StateError('$id has its middle out of view: $drawn');
        }
        continue;
      }
      if (view.intersect(drawn) != drawn) {
        throw StateError('$id is out of view: $drawn');
      }
    }
  },
  'expectItem': (c, step, value, nth) async {
    String? id() => value == 'lastImage'
        ? appProviderContainer.read(placedImageProvider).images.lastOrNull?.id
        : value as String;
    final wantedAt = switch (step['at']) {
      [final num x, final num y] => Offset(x.toDouble(), y.toDouble()),
      _ => null,
    };
    bool present() => _placedItems().any((item) =>
        item.id == id() &&
        (wantedAt == null || (item.position - wantedAt).distance < 0.5));
    final gone = step['gone'] == true;
    final until = DateTime.now().add(Duration(
        milliseconds: (((step['seconds'] ?? 0) as num) * 1000).round()));
    while (present() == gone && DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final shownId = id();
    final items = _placedItems().where((item) => item.id == shownId);
    final at = items.isEmpty
        ? 'gone'
        : '(${items.first.position.dx.toStringAsFixed(1)}, '
            '${items.first.position.dy.toStringAsFixed(1)})';
    _log('ITEM $value $at');
    if (items.isEmpty != gone) {
      throw StateError('$value is $at');
    }
    if (wantedAt != null &&
        (items.first.position - wantedAt).distance >= 0.5) {
      throw StateError(
          '$value is $at, expected (${wantedAt.dx}, ${wantedAt.dy})');
    }
  },
  'expectTag': (c, step, value, nth) async {
    final id = _itemId(value as String);
    final wanted = step['color'] as String?;
    // One entry while the item is on the page; an item that's gone has no
    // tag, which isn't a gray one.
    List<int?> tags() => [
          for (final text in c.read(textProvider))
            if (text.id == id) text.tagColorValue,
          for (final image in c.read(placedImageProvider).images)
            if (image.id == id) image.tagColorValue,
        ];
    String name(int? color) => color == null
        ? 'gray'
        : (color & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
    try {
      await _waitFor(
        () => tags().isNotEmpty && name(tags().first) == (wanted ?? 'gray'),
        (step['seconds'] ?? 0) as num,
      );
    } on TimeoutException {
      throw StateError(
        tags().isEmpty
            ? '$value is not on the page'
            : "$value's tag is ${name(tags().first)}, not ${wanted ?? 'gray'}",
      );
    }
  },
  'expectOpacity': (c, step, value, nth) async {
    int? opacity() => c
        .read(utilityProvider)
        .where((utility) => utility.id == value)
        .firstOrNull
        ?.customOpacityPercent;
    try {
      await _waitFor(
        () => opacity() == step['percent'],
        (step['seconds'] ?? 0) as num,
      );
    } on TimeoutException {
      throw StateError('$value is at ${opacity()}%, not ${step['percent']}%');
    }
    _log('OPACITY $value ${opacity()}%');
  },
  'expectDead': (c, step, value, nth) {
    final dead = c
        .read(agentProvider)
        .where((agent) => agent.state == AgentState.dead)
        .length;
    if (dead != value) throw StateError('$dead dead agents, expected $value');
  },
  'expectLineups': (c, step, value, nth) async {
    try {
      await _waitFor(
        () => c.read(lineUpProvider).links.length == value,
        ((step['seconds'] ?? 0) as num).toInt(),
      );
    } on TimeoutException {
      throw StateError(
        '${c.read(lineUpProvider).links.length} lineups, expected $value',
      );
    }
  },
  'expectImages': (c, step, value, nth) async {
    final imagesBy = DateTime.now().add(Duration(
        milliseconds: (((step['seconds'] ?? 0) as num) * 1000).round()));
    while (c.read(placedImageProvider).images.length != value &&
        DateTime.now().isBefore(imagesBy)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final images = c.read(placedImageProvider).images.length;
    final inLineups = [
      for (final link in c.read(lineUpProvider).links) ...link.images,
    ].length;
    if (images != value) {
      throw StateError('$images pictures, expected $value');
    }
    if (step['lineups'] case final int lineups when inLineups != lineups) {
      throw StateError('$inLineups lineup pictures, expected $lineups');
    }
  },
  'expectPicturesIn': (c, step, value, nth) async {
    final folder = await PlacedImageProvider.getImageFolder(
      c.read(strategyProvider).strategyId!,
    );
    if (!path.isWithin(value as String, folder.path)) {
      throw StateError('pictures are in ${folder.path}');
    }
    if (folder.listSync().isEmpty) {
      throw StateError('no pictures in ${folder.path}');
    }
  },
};
