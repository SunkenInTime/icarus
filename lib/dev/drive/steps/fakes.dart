part of '../drive.dart';

class _FakeSaver extends FilePicker {
  _FakeSaver(this.dir, this.typedName);
  final String dir;
  final String? typedName;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    await Directory(dir).create(recursive: true);
    final path = '$dir${Platform.pathSeparator}${typedName ?? fileName}';
    if (bytes != null) await File(path).writeAsBytes(bytes);
    _log('SAVE $path bytes=${bytes?.length}');
    return path;
  }

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async {
    await Directory(dir).create(recursive: true);
    return dir;
  }
}

/// A real file dialog opens outside the app, where nothing can answer it.
class _NoDialog extends FilePicker {
  Never _refuse() => throw StateError('the app asked for a file dialog, which '
      'a live session cannot reach; take a fakePick or fakeSaveDir step first');

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async =>
      _refuse();

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async =>
      _refuse();

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async =>
      _refuse();
}

class _FakeOpener extends FilePicker {
  _FakeOpener(this.filePath);
  final String filePath;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    final file = File(filePath);
    _log('PICK $filePath');
    return FilePickerResult([
      PlatformFile(
        path: filePath,
        name: file.uri.pathSegments.last,
        size: file.lengthSync(),
      ),
    ]);
  }
}

final _openedLinks = <String>[];

class _RecordingUrlLauncher extends UrlLauncherPlatform {
  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    _openedLinks.add(url);
    return true;
  }

  @override
  Future<bool> launch(
    String url, {
    required bool useSafariVC,
    required bool useWebView,
    required bool enableJavaScript,
    required bool enableDomStorage,
    required bool universalLinksOnly,
    required Map<String, String> headers,
    String? webOnlyWindowName,
  }) async {
    _openedLinks.add(url);
    return true;
  }
}

String _shownId(String id) {
  final items = _placedItems();
  if (items.any((item) => item.id == id)) return id;
  final copies = [
    for (final item in items)
      if (pageCopyRoot(item.id) == id) item.id,
  ];
  return copies.length == 1 ? copies.single : id;
}

List<PlacedWidget> _placedItems() {
  final c = appProviderContainer;
  return [
    ...c.read(agentProvider),
    ...c.read(abilityProvider),
    ...c.read(textProvider),
    ...c.read(placedImageProvider).images,
    ...c.read(utilityProvider),
  ];
}

const _whySyncMayBeOld = 'an error at sign-in can leave the status as it was; '
    'it is right again once a strategy opens or the app restarts';

bool _settled() {
  final c = appProviderContainer;
  // A script waits as it always has: it may not open a strategy after this.
  return !(_host.live && _syncMayBeOld) &&
      c.read(cloudMediaUploadQueueProvider).jobs.isEmpty &&
      c.read(cloudSyncStatusProvider) == CloudSyncStatus.synced;
}

String? _notStill() {
  final c = appProviderContainer;
  final scheduler = SchedulerBinding.instance;
  if (c.read(strategyOpeningProvider) case final opening?) {
    return 'strategy ${opening.strategyId} is still opening';
  }
  final phase = c.read(transitionProvider).phase;
  if (phase != PageTransitionPhase.idle) {
    return 'the page transition is ${phase.name}';
  }
  if (c.read(strategyPageSessionProvider).isApplyingPage) {
    return 'a page is still being applied';
  }
  // An animation always asks for the next frame. An open overlay only waits
  // for one, so callbacks alone don't mean anything moves.
  if (!scheduler.hasScheduledFrame) return null;
  final running = scheduler.transientCallbackCount;
  return running > 0
      ? '$running animations are running'
      : 'a frame is waiting to be drawn';
}

String? _appNotReady() {
  if (appProviderContainer.read(launchIntroProvider)?.intro ==
      LaunchIntro.splash) {
    return 'the splash is still playing';
  }
  if (_countOf((widget) => widget is FolderNavigator) == 0) {
    return 'the library is not on screen';
  }
  if (appProviderContainer.read(launchIntroProvider) == null &&
      !appProviderContainer.read(welcomeTourLaunchDecidedProvider) &&
      ModalRoute.of(_elementOf((widget) => widget is FolderNavigator))
              ?.isCurrent ==
          true) {
    return 'the launch has not decided about the welcome tour';
  }
  return _notStill();
}

String? _editorNotReady(String? name) {
  final c = appProviderContainer;
  final strategy = c.read(strategyProvider);
  final id = strategy.strategyId;
  if (id == null) return 'no strategy is open';
  if (name != null && strategy.strategyName != name) {
    return '"${strategy.strategyName}" is open, not "$name"';
  }
  final route = mouseNavigationRouteObserver.editorRoute;
  if (route is! ModalRoute || route.animation?.isCompleted != true) {
    return 'the editor is not on screen';
  }
  if (c.read(strategyOpeningProvider) != null) return 'the open is running';
  final page = c.read(strategyPageSessionProvider).activePageId;
  if (page == null) return 'no page is shown';
  if (!c.read(canvasShowsProvider.notifier).shows(id, page)) {
    return 'the canvas does not show page $page yet';
  }
  if (c.read(storePageNotReadProvider) case final notRead?) {
    return 'the store has not read page ${notRead.pagePublicId}';
  }
  if (!c.read(currentStrategyCapabilitiesProvider).canEditPages) {
    return 'page $page cannot be edited';
  }
  return _notStill();
}

Future<void> _waitUntilReady(String? Function() notReady, num seconds) async {
  final deadline = DateTime.now().add(
    Duration(milliseconds: (seconds * 1000).round()),
  );
  Duration? readyAtFrame;
  while (true) {
    final why = notReady();
    final frame = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    if (why == null && readyAtFrame == frame) return;
    readyAtFrame = why == null ? frame : null;
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('not ready after $seconds s: ${why ?? 'a frame was '
          'drawn between two looks'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

String _pageItems(ProviderContainer c) => jsonEncode([
      AgentProvider.objectToJson(c.read(agentProvider)),
      AbilityProvider.objectToJson(c.read(abilityProvider)),
      UtilityProvider.objectToJson(c.read(utilityProvider)),
      TextProvider.objectToJson(c.read(textProvider)),
      DrawingProvider.objectToJson(c.read(drawingProvider).elements),
      [for (final image in c.read(placedImageProvider).images) image.toJson()],
      LineUpProvider.objectToJson(c.read(lineUpProvider).graph),
    ]);

String _probe() {
  final c = appProviderContainer;
  final snapshot = c.read(remoteEditorSnapshotProvider).valueOrNull;
  final queue = c.read(strategyOpQueueProvider);
  return jsonEncode({
    'strategy': c.read(strategyProvider).strategyName,
    'remoteElements':
        snapshot?.activePage?.elements.where((e) => !e.deleted).length,
    'remoteLineups':
        snapshot?.activePage?.lineups.where((e) => !e.deleted).length,
    'queuedOps': queue.accountOutbox.workCount,
    'attention': queue.accountOutbox.strategies.values
        .fold<int>(0, (sum, strategy) => sum + strategy.attentionCount),
    'queueError': '${queue.lastError}',
    'mediaJobs': [
      for (final job in c.read(cloudMediaUploadQueueProvider).jobs)
        '${job.assetPublicId}:${_jobPhase(job)}',
    ],
    'syncStatus': _syncMayBeOld
        ? 'unknown: $_whySyncMayBeOld'
        : c.read(cloudSyncStatusProvider).name,
    'unsaved': c.read(strategySaveStateProvider).unsaved,
    'canLeave': c.read(strategySaveStateProvider).canLeaveSafely,
    'deletedPage': c.read(strategyPageSessionProvider).deletedPage?.name,
    'page': c.read(strategyPageSessionProvider).activePageId,
    'canvasHeld': c.read(strategySaveStateProvider.notifier).canvasHeld,
    'agentsOnPageInHive': _agentsOnPageInHive(c),
  });
}

int? _agentsOnPageInHive(ProviderContainer c) {
  final id = c.read(strategyProvider).strategyId;
  final pageId = c.read(strategyPageSessionProvider).activePageId;
  if (id == null || pageId == null) return null;
  final stored = const LocalLibrary().storedStrategy(id);
  return stored?.pages
      .where((page) => page.id == pageId)
      .firstOrNull
      ?.agentData
      .length;
}

Future<void> _place(
  String id,
  Offset target,
  void Function(Offset) moveTo,
) async {
  await Future<void>.delayed(const Duration(milliseconds: 300));
  await _frames();
  final at = _itemCenter(id);
  final coordinates = CoordinateSystem.instance;
  final zoom = appProviderContainer.read(screenZoomProvider);
  final onScreen = (coordinates.screenToCoordinate(target) -
          coordinates.screenToCoordinate(at)) /
      zoom;
  final delta =
      appProviderContainer.read(mapProvider).isAttack ? onScreen : -onScreen;
  moveTo(const Offset(500, 500) + delta);
  await Future<void>.delayed(const Duration(milliseconds: 300));
  await _frames();
}

Future<List<String>> _storeLines(Future<List<String>> lines) async {
  try {
    return await lines;
  } on StoreStepFailed catch (failed) {
    failed.problems.forEach(_log);
    throw StateError('the library store step failed');
  }
}

Future<void> _waitUntil(Future<bool> Function() condition, num seconds) async {
  final deadline = DateTime.now().add(
    Duration(milliseconds: (seconds * 1000).round()),
  );
  while (!await condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('waited $seconds s');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}
