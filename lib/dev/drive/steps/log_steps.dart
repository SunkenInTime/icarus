part of '../drive.dart';

final Map<String, _StepHandler> _logSteps = {
  'mark': (c, step, value, nth) {
    _marks[value as String] = Stopwatch()..start();
  },
  'watchPicture': (c, step, value, nth) {
    _pictureWatches.add(
      _watchPicture(value as String, step['gone'] as String?),
    );
  },
  'watchFrames': (c, step, value, nth) async {
    if (value == true) {
      _watchingFrames = true;
      unawaited(_watchFrames());
    } else {
      _watchingFrames = false;
      await _frames();
      _log(
        'FRAMES ${step['tag']} frames=$_framesSeen '
        'worstGap=${_worstFrameGap.inMilliseconds} ms '
        'over50ms=$_gapsOver50',
      );
    }
  },
  'logImages': (c, step, value, nth) async {
    await _logImages(value as String);
  },
  'shot': (c, step, value, nth) async {
    await _shot(value as String);
  },
  'framesStart': (c, step, value, nth) {
    _frameTimings.clear();
    forgetNoticeFrames();
    SchedulerBinding.instance.addTimingsCallback(_frameTimings.addAll);
  },
  'framesLog': (c, step, value, nth) async {
    final counted = _frameTimings.length;
    final reported = DateTime.now().add(const Duration(seconds: 2));
    while (noticeFramesUntimed(_frameTimings) &&
        DateTime.now().isBefore(reported)) {
      await _frames(1);
    }
    SchedulerBinding.instance.removeTimingsCallback(_frameTimings.addAll);
    final timings = _frameTimings.take(counted);
    String times(Iterable<Duration> durations) {
      final ms = [for (final d in durations) d.inMicroseconds / 1000]..sort();
      if (ms.isEmpty) return 'none';
      String at(double share) =>
          ms[((ms.length - 1) * share).round()].toStringAsFixed(2);
      return 'p50 ${at(.5)} p90 ${at(.9)} p99 ${at(.99)} worst ${at(1)}';
    }
    _log('FRAMES $value n=${timings.length} '
        'build ${times(timings.map((t) => t.buildDuration))} '
        'raster ${times(timings.map((t) => t.rasterDuration))}');
    _log(
        'FRAMES $value after a list notice ${switch (noticeFramesLine(_frameTimings)) {
      '' => 'none',
      final line => line,
    }}');
  },
  'burst': (c, step, value, nth) async {
    // Its failure is held until the shots are in, then fails this step.
    final during = step['during'] == null
        ? null
        : _run((step['during'] as Map).cast<String, dynamic>())
            .then<Object?>((_) => null, onError: (Object error) => error);
    for (var i = 0; i < ((step['count'] ?? 10) as int); i++) {
      final file = '$value-${i.toString().padLeft(3, '0')}.png';
      final transition = await _shot(file);
      _log('BURST $file ${transition.phase.name} '
          '${transition.progress.toStringAsFixed(3)}');
      await Future<void>.delayed(
        Duration(milliseconds: (step['every'] ?? 100) as int),
      );
    }
    if (await during case final Object failure) throw failure;
  },
  'logLineups': (c, step, value, nth) {
    if (step['frames'] case final int frames) {
      var frame = 0;
      void logFrame(Duration _) {
        final links = [
          for (final link in c.read(lineUpProvider).links) link.id,
        ];
        _log('LINEUPS $value frame ${frame++} $links');
        if (frame >= frames) return;
        SchedulerBinding.instance
          ..addPostFrameCallback(logFrame)
          ..scheduleFrame();
      }

      SchedulerBinding.instance
        ..addPostFrameCallback(logFrame)
        ..scheduleFrame();
      return;
    }
    final lineUps = c.read(lineUpProvider);
    String at(Offset? p) => p == null
        ? 'gone'
        : '(${p.dx.toStringAsFixed(1)}, ${p.dy.toStringAsFixed(1)})';
    _log('LINEUPS $value ${[
      for (final link in lineUps.links)
        '${link.id} '
            'origin@${at(lineUps.originById(link.originId)?.agent.position)} '
            'landing@${at(lineUps.landingById(link.landingId)?.ability.position)}',
    ]}');
  },
  'logCoords': (c, step, value, nth) {
    final canvas = _canvasSize();
    _log(
      'COORDS $value canvas=${_size(canvas)} '
      'coordinates=${_size(CoordinateSystem.instance.playAreaSize)} '
      'agents=${[
        for (final a in c.read(agentProvider))
          '${a.id}@(${a.position.dx.toStringAsFixed(1)}, '
              '${a.position.dy.toStringAsFixed(1)})'
      ]}',
    );
  },
  'logWeapons': (c, step, value, nth) {
    _log('WEAPONS $value ${jsonEncode({
          for (final agent in c.read(agentProvider))
            agent.id: agent.weapon.name,
        })}');
  },
  'logCaptions': (c, step, value, nth) {
    _log('CAPTIONS $value ${jsonEncode({
          for (final item in _placedItems()) item.id: item.caption,
        })}');
  },
  'logWalls': (c, step, value, nth) {
    _log('WALLS $value ${[
      for (final ability in c.read(abilityProvider))
        '${ability.id}@(${ability.position.dx.toStringAsFixed(1)}, '
            '${ability.position.dy.toStringAsFixed(1)}) '
            'wall=${ability.wallPath?.map(
                  (p) => '(${p.dx.toStringAsFixed(1)}, '
                      '${p.dy.toStringAsFixed(1)})',
                ).toList()}',
    ]}');
  },
  'logDoors': (c, step, value, nth) {
    _log('DOORS $value ${changedMapDoors(
      c.read(utilityProvider),
      c.read(mapProvider).currentMap,
    ).toList()..sort()} rows=${c.read(utilityProvider).where(
          (utility) => utility.mapDoor != null,
        ).length}');
  },
  'logUtilities': (c, step, value, nth) {
    _log('UTILITIES $value ${[
      for (final utility in c.read(utilityProvider))
        '${utility.id} ${utility.type.name}@'
            '(${utility.position.dx.toStringAsFixed(1)}, '
            '${utility.position.dy.toStringAsFixed(1)}) '
            'door=${utility.mapDoor}',
    ]}');
  },
  'logLibrary': (c, step, value, nth) {
    _logLibrary('$value', libraryOnScreen());
  },
  'logPagesBar': (c, step, value, nth) {
    _logPagesBar('$value', pagesBarOnScreen());
  },
  'logPage': (c, step, value, nth) {
    _log(
      'PAGE $value strategy=${c.read(strategyProvider).strategyName} '
      'agents=${c.read(agentProvider).length} '
      'abilities=${c.read(abilityProvider).length} '
      'texts=${c.read(textProvider).length} '
      'drawings=${c.read(drawingProvider).elements.length} '
      'images=${c.read(placedImageProvider).images.length} '
      'utilities=${[
        for (final u in c.read(utilityProvider))
          '${u.type.name}/${u.angle}@'
              '${u.position.dx.toStringAsFixed(1)},'
              '${u.position.dy.toStringAsFixed(1)}'
              '${u.customLength == null ? '' : ' ${u.customLength!.toStringAsFixed(1)}x${u.customWidth!.toStringAsFixed(1)}'}'
              '${u.isZone ? ' zone' : ''}',
      ]} '
      'lineups=${c.read(lineUpProvider).graph.links.length} '
      'selected=${c.read(canvasSelectionProvider).length} '
      'tool=${c.read(interactionStateProvider).name} '
      'agentSize=${c.read(strategySettingsProvider).agentSize} '
      'abilitySize=${c.read(strategySettingsProvider).abilitySize}',
    );
  },
  'logTexts': (c, step, value, nth) {
    _log('TEXTBOXES $value ${jsonEncode([
          for (final text in c.read(textProvider))
            {
              'id': text.id,
              'x': text.position.dx,
              'y': text.position.dy,
              'width': text.size,
              'text': text.text,
            },
        ])}');
  },
  'logMemory': (c, step, value, nth) {
    _log(memoryLine(value as String));
  },
  'probe': (c, step, value, nth) {
    _log('PROBE $value ${_probe()}');
  },
  'texts': (c, step, value, nth) {
    final seen = <String>[];
    void visit(Element element) {
      final widget = element.widget;
      if (widget is Text) {
        seen.add(widget.data ?? widget.textSpan?.toPlainText() ?? '');
      }
      element.visitChildElements(visit);
    }
    WidgetsBinding.instance.rootElement?.visitChildElements(visit);
    _log('TEXTS ${jsonEncode(seen)}');
  },
};

final _marks = <String, Stopwatch>{};
final _pictureWatches = <Future<void>>[];


/// Waits for a pasted picture to be drawn: the only image this large on
/// screen, whether in a dialog or on the canvas.
Future<void> _watchPicture(String mark, String? gone) async {
  bool drawn() =>
      _elementOrNull((w) => w is RawImage && (w.image?.width ?? 0) >= 500) !=
      null;

  bool left() {
    if (gone == null) return true;
    return _elementOrNull((w) => _isText(w, gone)) == null;
  }

  final deadline = DateTime.now().add(const Duration(seconds: 60));
  while (!(left() && drawn())) {
    if (DateTime.now().isAfter(deadline)) {
      _failedSteps++;
      _log('FAIL $mark: the picture was never drawn');
      return;
    }
    SchedulerBinding.instance.scheduleFrame();
    await SchedulerBinding.instance.endOfFrame;
  }
  _log('TIMED $mark drawn after ${_marks[mark]!.elapsedMilliseconds} ms');
}

var _watchingFrames = false;
var _framesSeen = 0;
var _gapsOver50 = 0;
var _worstFrameGap = Duration.zero;

/// Asks for frames without a pause and times each from its start to the end
/// of its raster, so a stall on either thread shows.
Future<void> _watchFrames() async {
  _framesSeen = 0;
  _gapsOver50 = 0;
  _worstFrameGap = Duration.zero;
  void note(List<ui.FrameTiming> timings) {
    for (final timing in timings) {
      final took = timing.totalSpan;
      _framesSeen++;
      if (took > _worstFrameGap) _worstFrameGap = took;
      if (took.inMilliseconds > 50) _gapsOver50++;
    }
  }

  SchedulerBinding.instance.addTimingsCallback(note);
  var last = Stopwatch()..start();
  while (_watchingFrames) {
    SchedulerBinding.instance.scheduleFrame();
    await SchedulerBinding.instance.endOfFrame;
    final gap = last.elapsed;
    last = Stopwatch()..start();
    if (gap > _worstFrameGap) _worstFrameGap = gap;
    if (gap.inMilliseconds > 50) _gapsOver50++;
  }
  SchedulerBinding.instance.removeTimingsCallback(note);
}

/// Every picture on the page and in its lineups, with the file it saved and
/// the box it draws in.
Future<void> _logImages(String tag) async {
  final c = appProviderContainer;
  final strategy = c.read(strategyProvider);
  Future<String> file(String id, String? extension) async {
    final saved = File(
      PlacedImageProvider.buildImageFilePath(
        (await PlacedImageProvider.getImageFolder(strategy.strategyId!)).path,
        id,
        extension ?? '',
      ),
    );
    return saved.existsSync() ? '${saved.lengthSync()} bytes' : 'no file';
  }

  for (final image in c.read(placedImageProvider).images) {
    final box = _elementOrNull((w) => w.key == ValueKey('entity-${image.id}'))
        ?.findRenderObject();
    _log(
      'IMAGE $tag id=${image.id} picture=${image.pictureId} '
      'ext=${image.fileExtension} aspect=${image.aspectRatio} '
      'scale=${image.scale} '
      'at=(${image.position.dx}, ${image.position.dy}) '
      'box=${box is RenderBox ? _size(box.size) : 'none'} '
      'file=${await file(image.pictureId, image.fileExtension)}',
    );
  }
  for (final link in c.read(lineUpProvider).links) {
    for (final image in link.images) {
      _log(
        'LINEUP-IMAGE $tag link=${link.id} id=${image.id} '
        'ext=${image.fileExtension} '
        'file=${await file(image.id, image.fileExtension)}',
      );
    }
  }
  for (final job in c.read(cloudMediaUploadQueueProvider).jobs) {
    _log(
      'JOB $tag ${job.assetPublicId} ${_jobPhase(job)} ${job.mimeType}',
    );
  }
}

String _jobPhase(CloudMediaUploadJob job) => switch (job.phase) {
      MediaWaitingToUpload() => 'waiting',
      MediaUploaded() => 'uploaded',
      MediaUploadFailed(:final attempts, :final why) =>
        'failed attempts=$attempts why=$why',
    };

