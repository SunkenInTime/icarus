import 'dart:async';
import 'dart:developer';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/cloud_library_copy.dart';
import 'package:icarus/collab/cloud_payload_upgrade.dart';
import 'package:icarus/collab/cloud_strategy_copy_box.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/live_watch.dart';
import 'package:icarus/collab/store_editor_snapshot.dart';
import 'package:icarus/config/drive_build.dart';
import 'package:icarus/library_store/cloud_sender_provider.dart'
    show oldWorkMoverProvider;
import 'package:icarus/library_store/old_work_move.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/cloud_copy_scope_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/editor_draw_source.dart';
import 'package:icarus/providers/collab/editor_subscriptions_provider.dart';
import 'package:icarus/providers/collab/held_page_watch.dart';
import 'package:icarus/providers/collab/strategy_copy_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/strategy/local_draft.dart';
import 'package:icarus/services/cloud_usage_meter.dart';
import 'package:icarus_library/icarus_library.dart'
    show
        Account,
        CloudStrategy,
        ContentNotRead,
        ContentShown,
        DraftEdited,
        Found,
        InUnreadableStrategy,
        LibraryEdited,
        LibraryStore,
        NotFound,
        NotRead,
        Standing,
        StoreChange,
        StoredResultsDropped,
        StoredTrashUnreadable,
        StrategyContent,
        StrategyEdited,
        StrategyRefreshed,
        StrategyRead,
        StrategyRefused,
        standingOf;

sealed class _StoreShell {
  const _StoreShell();
}

final class _ShellDrawn extends _StoreShell {
  const _ShellDrawn(this.read, this.shell);

  final StrategyRead read;

  final RemoteStrategyShell shell;
}

final class _ShellNotYet extends _StoreShell {
  const _ShellNotYet();
}

final class _ShellFromAStoppedStore extends _StoreShell {
  const _ShellFromAStoppedStore();
}

sealed class _PageRead {
  const _PageRead();
}

final class _PageFound extends _PageRead {
  const _PageFound(this.page);

  final RemotePageSnapshot page;
}

final class _PageNotThere extends _PageRead {
  const _PageNotThere();
}

final class _PageFromAStoppedStore extends _PageRead {
  const _PageFromAStoppedStore();
}

final class _ShellLost extends _StoreShell {
  const _ShellLost(this.outcome);

  final EditorOutcome Function(StackTrace stackTrace) outcome;
}

final class StoreDrawSource implements EditorDrawSource {
  StoreDrawSource(
    this._host, {
    required LibraryStore store,
    required this.reader,
    required String strategyPublicId,
    required String? activePagePublicId,
    this.draft,
  })  : _store = store,
        _strategyPublicId = strategyPublicId,
        _pagePublicId = activePagePublicId;

  static const showsWithin = Duration(seconds: 30);

  final EditorDrawHost _host;
  LibraryStore _store;
  final Account? reader;
  final LocalDraft? draft;
  final _rows = StoreRowsConverted();
  final Expando<bool> _notRead = Expando('notRead');
  final Expando<StrategyRead> _readOf = Expando('readOf');
  final Expando<LibraryStore> _readFrom = Expando('readFrom');
  final _settled = Completer<void>();
  String? _strategyPublicId;
  String? _pagePublicId;
  StreamSubscription<StoreChange>? _changes;
  Set<String>? _serverPages;
  Timer? _confirmAccess;
  Timer? _moveAgain;
  var _oldWorkMoved = true;
  Future<void>? _drawing;
  var _drawAgain = false;
  var _drew = false;
  var _lost = false;
  var _closed = false;
  var _keptWhole = false;

  late final _shellWatch = LiveWatch<String, RemoteStrategyShell>(
    start: _startShellWatch,
    onValue: _heardShell,
    onError: _shellWatchAnswered,
    report: (what, error) => _watchSaid('shell_subscription', what, error),
    onState: (watching) => _host.listeningToStrategy(this, watching),
  );

  late final _pageWatch = LiveWatch<String, RemotePageSnapshot>(
    start: _watchPage,
    onValue: _heardPage,
    onError: _pageWatchAnswered,
    isGoneOrRefused: _goneOrRefused,
    onGoneOrRefused: (_, __) => _askTheShell(),
    report: (what, error) => _watchSaid('page_subscription', what, error),
    onState: (watching) {
      _host.listening(this, watching);
      _noteNotRead(_host.drawn.valueOrNull?.activePage);
    },
  );

  Ref get _ref => _host.ref;

  @override
  String? get strategyPublicId => _strategyPublicId;

  @override
  String? get pagePublicId => _pagePublicId;

  StrategyRead? readOf(RemoteEditorSnapshot snapshot) =>
      _readOf[snapshot.shell];

  LibraryStore? readFrom(RemoteEditorSnapshot snapshot) => switch (snapshot) {
        RemoteEditorSnapshot(:final activePage?) => _readFrom[activePage],
        _ => null,
      };

  @override
  Future<void> watch() async {
    final strategyPublicId = _strategyPublicId;
    if (strategyPublicId == null) return;
    final opened = _host.drawn.valueOrNull;
    final reader = this.reader;
    if (reader != null) {
      _watchShell();
      _watchShownPage();
      _oldWorkMoved = !_ref
          .read(oldWorkMoverProvider)
          .holdsWorkFor(strategyPublicId, reader);
    }
    _listenToStore(strategyPublicId);
    _noteNotRead(opened?.activePage);
    final bound = Timer(showsWithin, _settle);
    _drawSoon();
    await _settled.future;
    bound.cancel();
    if (_closed || _drew || _lost) return;
    _host.tell(this, NotKeptOffline(strategyPublicId, StackTrace.current));
  }

  void _keepWhole() {
    final strategyPublicId = _strategyPublicId;
    if (_keptWhole || strategyPublicId == null || _copyScope == null) return;
    _keptWhole = true;
    _ref
        .read(strategyCopyRefresherProvider.notifier)
        .keepOpenedStrategy(strategyPublicId);
  }

  void rebind(LibraryStore store) {
    final strategyPublicId = _strategyPublicId;
    if (_closed || strategyPublicId == null || identical(_store, store)) return;
    _store = store;
    _listenToStore(strategyPublicId);
    _drawSoon();
  }

  void _listenToStore(String strategyPublicId) {
    unawaited(_changes?.cancel());
    _changes = _store.changes.listen((change) {
      if (_closed || !_isOf(change, strategyPublicId, draft != null)) return;
      _changesHeard++;
      if (_changesWait) return;
      _changesWait = true;
      _drawAfterChanges(_changesHeard, quiet: false);
    });
  }

  var _changesHeard = 0;
  var _changesWait = false;

  void _drawAfterChanges(int heard, {required bool quiet}) =>
      scheduleMicrotask(() {
        if (_changesHeard != heard) {
          return _drawAfterChanges(_changesHeard, quiet: false);
        }
        if (!quiet) return _drawAfterChanges(heard, quiet: true);
        _changesWait = false;
        _drawSoon();
      });

  @override
  Future<RemotePageSnapshot> fetchPage(String pagePublicId) async {
    final strategyPublicId = _strategyPublicId;
    if (strategyPublicId == null) {
      throw StateError('No cloud strategy is open.');
    }
    if (!_listed(pagePublicId)) await _draw();
    return switch (await _storePage(strategyPublicId, pagePublicId)) {
      _PageFound(:final page) => page,
      _PageNotThere() => throw StateError(
          'Page $pagePublicId is not in the store\'s $strategyPublicId.'),
      _PageFromAStoppedStore() => throw StateError(
          'Page $pagePublicId was read from a store that has stopped.'),
    };
  }

  bool _listed(String pagePublicId) =>
      _host.drawn.valueOrNull?.pages
          .any((page) => page.publicId == pagePublicId) ??
      false;

  @override
  Future<RemotePageSnapshot?> setActivePage(
    String? pagePublicId, {
    RemotePageSnapshot? fetched,
  }) async {
    if (_strategyPublicId == null || pagePublicId == _pagePublicId) {
      return _host.drawn.valueOrNull?.activePage;
    }
    _showPage(pagePublicId);
    await _draw();
    return pagePublicId == _pagePublicId
        ? _host.drawn.valueOrNull?.activePage
        : null;
  }

  @override
  void showFetchedPage(RemotePageSnapshot fetched) {
    _showPage(fetched.page.publicId);
    final current = _host.drawn.valueOrNull;
    if (current != null && fetched.page.publicId == _pagePublicId) {
      final shown = _upgraded(fetched, current.header.mapData);
      _host.draw(this, current.copyWith(activePage: shown));
      if (reader != null) _host.reconcilePageMedia(_strategyPublicId, fetched);
    }
    _noteNotRead(fetched);
    _drawSoon();
  }

  @override
  Future<void> watchShownPage() async => _watchShownPage();

  @override
  Future<void> refresh() async {
    if (_strategyPublicId == null) return;
    await _draw();
  }

  @override
  Future<void> showRestoredPage(String pagePublicId) async {
    if (_strategyPublicId == null) return;
    _showPage(pagePublicId);
    await refresh();
  }

  @override
  void upgradeCleared() => unawaited(refresh());

  @override
  void incidentCleared() {
    _shellWatch.show(null);
    _watchShell();
    _pageWatch.show(null);
    _watchShownPage();
  }

  @override
  void offlineChanged({required bool? before, required bool now}) {
    if (before != now) _drawSoon();
    if (before != true || now) return;
    _shellWatch.online();
    _pageWatch.online();
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _strategyPublicId = null;
    _pagePublicId = null;
    _confirmAccess?.cancel();
    _confirmAccess = null;
    _moveAgain?.cancel();
    _moveAgain = null;
    unawaited(_changes?.cancel());
    _changes = null;
    _shellWatch.close();
    _serverPages = null;
    _pageWatch.close();
    _settle();
    _host.notRead(null);
  }

  void _settle() {
    if (!_settled.isCompleted) _settled.complete();
  }

  void _showPage(String? pagePublicId) {
    if (pagePublicId == _pagePublicId) return;
    _pagePublicId = pagePublicId;
    _pageWatch.show(null);
  }

  void _watchShownPage() {
    if (reader == null) return;
    final pageId = _pagePublicId;
    final listed = _serverPages;
    _pageWatch.show(pageId == null ||
            _closed ||
            (listed != null && !listed.contains(pageId))
        ? null
        : pageId);
  }

  void _watchShell() {
    if (reader == null) return;
    _shellWatch.show(_strategyPublicId);
  }

  Stream<RemoteStrategyShell> _startShellWatch(String strategyPublicId) {
    final scope = _copyScope;
    return _ref
        .read(editorSubscriptionsProvider)
        .shell(strategyPublicId)
        .map((shell) {
      _keepShell(shell, scope: scope);
      _keepWhole();
      return shell;
    });
  }

  bool _heardShell(String strategyPublicId, RemoteStrategyShell shell) {
    if (_ref.read(authProvider).hasActiveAuthIncident) return false;
    _serverPages = {for (final page in shell.pages) page.publicId};
    _watchShownPage();
    return true;
  }

  void _shellWatchAnswered(String strategyPublicId, Object error) {
    if (_needsUser(error, source: 'shell_subscription')) return;
    if (_goneOrRefused(error)) _askTheShell();
  }

  Stream<RemotePageSnapshot> _watchPage(String pagePublicId) {
    final strategyPublicId = _strategyPublicId;
    if (strategyPublicId == null) {
      throw StateError('No cloud strategy is open.');
    }
    final shown = _host.drawn.valueOrNull?.activePage;
    CloudUsageMeter.instance.pageWatched(
      shown != null && shown.page.publicId == pagePublicId
          ? shown.elements.length + shown.lineups.length
          : 0,
    );
    final scope = _copyScope;
    final watch = _ref.read(editorSubscriptionsProvider).page(
          strategyPublicId: strategyPublicId,
          pagePublicId: pagePublicId,
        );
    return (driveBuild ? HeldPageWatch.of(watch, pagePublicId) : watch)
        .map((page) {
      _keepPage(page, scope: scope);
      return page;
    });
  }

  bool _heardPage(String pagePublicId, RemotePageSnapshot page) =>
      _pagePublicId == pagePublicId &&
      _host.drawn.valueOrNull != null &&
      !_ref.read(authProvider).hasActiveAuthIncident;

  void _watchSaid(String source, String what, Object? error) =>
      AppErrorReporter.reportWarning(
        what,
        source: 'remote_editor:$source',
        error: error,
      );

  void _pageWatchAnswered(String pagePublicId, Object error) =>
      _needsUser(error, source: 'page_subscription');

  bool _needsUser(Object error, {required String source}) {
    if (isConvexUnauthenticatedError(error)) {
      _host.signInNeeded(
        error,
        StackTrace.current,
        source: 'remote_editor:$source',
      );
      return true;
    }
    return _host.updateRequired(error);
  }

  static bool _goneOrRefused(Object error) =>
      isTypedConvexNotFoundError(error) ||
      isTypedConvexForbiddenError(error) ||
      isShareLinkRevokedError(error);

  void _askTheShell() {
    _drawSoon();
    _confirmAccess?.cancel();
    _confirmAccess = Timer(
      const Duration(milliseconds: 120),
      () => unawaited(_confirmStillOpens()),
    );
  }

  Future<void> _confirmStillOpens() async {
    final strategyPublicId = _strategyPublicId;
    if (strategyPublicId == null) return;
    try {
      await _ref.read(editorSubscriptionsProvider).readShell(strategyPublicId);
    } catch (error) {
      if (_closed ||
          !(isTypedConvexForbiddenError(error) ||
              isTypedConvexNotFoundError(error)) ||
          !_ref.read(authProvider).isAuthenticated) {
        return;
      }
      _lose(strategyPublicId,
          (stackTrace) => AccessLost(strategyPublicId, stackTrace));
    }
  }

  static bool _isOf(
    StoreChange change,
    String strategyPublicId,
    bool drafts,
  ) =>
      switch (change) {
        StrategyEdited(strategyPublicId: final id) ||
        StrategyRefreshed(strategyPublicId: final id) ||
        StrategyRefused(strategyPublicId: final id) ||
        StoredResultsDropped(strategyPublicId: final id) ||
        StoredTrashUnreadable(strategyPublicId: final id) =>
          id == strategyPublicId,
        LibraryEdited(:final summaries) =>
          summaries.any((summary) => summary.publicId == strategyPublicId),
        DraftEdited(strategyPublicId: final id) =>
          drafts && id == strategyPublicId,
      };

  void _drawSoon() {
    if (_closed) return;
    unawaited(_draw());
  }

  Future<void> _draw() async {
    if (_drawing case final drawing?) {
      _drawAgain = true;
      return drawing;
    }
    final drawn = Completer<void>();
    _drawing = drawn.future;
    try {
      do {
        _drawAgain = false;
        await _drawOnce();
      } while (_drawAgain && !_closed);
    } finally {
      _drawing = null;
      drawn.complete();
    }
  }

  Future<void> _drawOnce() async {
    final strategyPublicId = _strategyPublicId;
    if (strategyPublicId == null || _store.isClosing) return;
    final reader = this.reader;
    if (!_oldWorkMoved && reader != null) {
      final moving = _store;
      final mover = _ref.read(oldWorkMoverProvider);
      final moved = await mover.move(moving, reader, strategyPublicId);
      if (_closed || !_stillOpen(moving)) return;
      _oldWorkMoved = switch (moved) {
        NoOldWork() ||
        OldWorkMoved() ||
        OldWorkLeft() =>
          !mover.holdsWorkFor(strategyPublicId, reader),
        OldWorkWaits() || OldWorkNeedsPages() => false,
      };
      if (!_oldWorkMoved) {
        _moveAgain?.cancel();
        _moveAgain = Timer(const Duration(seconds: 2), _drawSoon);
      }
    }
    final RemoteStrategyShell shell;
    switch (await _storeShell(strategyPublicId)) {
      case _ShellNotYet() || _ShellFromAStoppedStore():
        return;
      case _ShellLost(:final outcome):
        if (_closed) return;
        _lose(strategyPublicId, outcome);
        return;
      case _ShellDrawn(shell: final drawn, :final read):
        if (_closed) return;
        shell = drawn;
        _readOf[shell] = read;
    }
    var pagePublicId = _pagePublicId;
    if (pagePublicId == null ||
        !shell.pages.any((page) => page.publicId == pagePublicId)) {
      pagePublicId = ([...shell.pages]
            ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex)))
          .firstOrNull
          ?.publicId;
      _showPage(pagePublicId);
    }
    final read = pagePublicId == null
        ? const _PageNotThere()
        : await _storePage(strategyPublicId, pagePublicId, shell: shell);
    if (_closed || pagePublicId != _pagePublicId) return;
    final RemotePageSnapshot? page;
    switch (read) {
      case _PageFromAStoppedStore():
        return;
      case _PageNotThere():
        page = null;
      case _PageFound(page: final found):
        page = found;
    }
    final shown = page == null ? null : _upgraded(page, shell.header.mapData);
    final current = _host.drawn.valueOrNull?.activePage;
    _host.draw(this, RemoteEditorSnapshot(shell: shell, activePage: shown));
    _drew = true;
    _settle();
    _noteNotRead(shown);
    if (shown != null &&
        reader != null &&
        !identical(shown, current) &&
        _notRead[shown] != true) {
      _host.reconcilePageMedia(strategyPublicId, shown);
    }
    _watchShownPage();
  }

  bool _stillOpen(LibraryStore readFrom) =>
      identical(readFrom, _store) && !readFrom.isClosing;

  Future<_StoreShell> _storeShell(String strategyPublicId) async {
    final readFrom = _store;
    final read = await (draft?.readStrategy() ??
        readFrom.readStrategy(strategyPublicId));
    if (!_stillOpen(readFrom)) return const _ShellFromAStoppedStore();
    return switch (read) {
      Found(value: StrategyContent(sync: final CloudStrategy cloud))
          when standingOf(cloud.queue) == Standing.deletedOnServer =>
        _ShellLost((stackTrace) => AccessLost(strategyPublicId, stackTrace)),
      Found(:final value) => switch (storeShellOf(value, reader)) {
          final shell? => _ShellDrawn(value, shell),
          null => _ShellLost((stackTrace) => ReadFailed(
              StateError('The store holds $strategyPublicId with no '
                  'readable strategy row'),
              stackTrace)),
        },
      NotFound() when !_drew => const _ShellNotYet(),
      NotFound() =>
        _ShellLost((stackTrace) => AccessLost(strategyPublicId, stackTrace)),
      NotRead(:final failure) => _ShellLost((stackTrace) => ReadFailed(
          StateError('The store could not read $strategyPublicId: $failure'),
          stackTrace)),
      InUnreadableStrategy() => _ShellLost((stackTrace) => ReadFailed(
          StateError(
              'The store cannot read the strategy row of $strategyPublicId'),
          stackTrace)),
    };
  }

  void _lose(
    String strategyPublicId,
    EditorOutcome Function(StackTrace stackTrace) outcome,
  ) {
    final told = outcome(StackTrace.current);
    switch (told) {
      case AccessLost():
        log('Strategy $strategyPublicId is gone, or no longer this reader\'s',
            name: 'remote_editor');
        if (reader != null) _forgetCopy(strategyPublicId);
        _host.tell(this, told);
        close();
      case ReadFailed(:final error):
        AppErrorReporter.reportWarning(
          'Reading the open cloud strategy from the store failed.',
          source: 'remote_editor:store',
          error: error,
        );
        _host.tell(this, told);
      case NotKeptOffline():
        _host.tell(this, told);
    }
    _lost = true;
    _settle();
  }

  Future<_PageRead> _storePage(
    String strategyPublicId,
    String pagePublicId, {
    RemoteStrategyShell? shell,
  }) async {
    final RemoteStrategyShell drawn;
    if (shell != null) {
      drawn = shell;
    } else {
      switch (await _storeShell(strategyPublicId)) {
        case _ShellDrawn(:final shell):
          drawn = shell;
        case _ShellFromAStoppedStore():
          return const _PageFromAStoppedStore();
        case _ShellNotYet() || _ShellLost():
          return const _PageNotThere();
      }
    }
    if (_closed) return const _PageNotThere();
    final readFrom = _store;
    if (readFrom.isClosing) return const _PageFromAStoppedStore();
    final read = await (draft?.readPage(pagePublicId) ??
        readFrom.readPage(strategyPublicId, pagePublicId));
    if (!_stillOpen(readFrom)) return const _PageFromAStoppedStore();
    final content = switch (read) {
      Found(:final value) => value,
      NotFound() || NotRead() || InUnreadableStrategy() => null,
    };
    if (content == null) return const _PageNotThere();
    final page = storePageOf(content, drawn, _rows);
    if (page == null) return const _PageNotThere();
    _notRead[page] = switch (content.content) {
      ContentShown() => false,
      ContentNotRead() => true,
    };
    _readFrom[page] = readFrom;
    return _PageFound(page);
  }

  RemotePageSnapshot _upgraded(RemotePageSnapshot page, String mapData) {
    final upgraded = upgradeRemotePageSnapshot(page, mapData);
    if (_notRead[page] case final notRead?) _notRead[upgraded] = notRead;
    if (_readFrom[page] case final store?) _readFrom[upgraded] = store;
    return upgraded;
  }

  void _noteNotRead(RemotePageSnapshot? shown) {
    if (_closed) return;
    if (!_oldWorkMoved) {
      _host.notRead(StorePageNotRead(
        shown?.page.publicId ?? _pagePublicId,
        needsConnection: false,
        oldWorkToMove: true,
      ));
      return;
    }
    _host.notRead(
      shown != null && _notRead[shown] == true
          ? StorePageNotRead(
              shown.page.publicId,
              needsConnection: _serverCannotAnswer ||
                  switch (_pageWatch.state) {
                    Listening() || NothingToWatch() => false,
                    final unheard =>
                      unheard.onChip && unheard.key == shown.page.publicId,
                  },
            )
          : null,
    );
  }

  bool get _serverCannotAnswer =>
      _ref.read(cloudOfflineProvider) ||
      !_ref.read(convexConnectionSnapshotProvider);

  CloudCopyScope? get _copyScope => _ref.read(cloudCopyScopeProvider);

  CloudStrategyCopyStore get _copy => _ref.read(cloudStrategyCopyStoreProvider);

  void _keepShell(RemoteStrategyShell shell, {required CloudCopyScope? scope}) {
    final answer = shell.serverAnswer;
    if (answer == null || scope == null) return;
    final askedAt = DateTime.now();
    _keep(() => _copy.writeShell(
          scope,
          answer,
          askedAt: askedAt,
          arrivedAt: askedAt,
        ));
  }

  void _keepPage(RemotePageSnapshot page, {required CloudCopyScope? scope}) {
    final answer = page.serverAnswer;
    if (answer == null || scope == null) return;
    final askedAt = DateTime.now();
    _keep(() => _copy.writePage(
          scope,
          page.page.strategyPublicId,
          answer,
          askedAt: askedAt,
          arrivedAt: askedAt,
        ));
  }

  void _forgetCopy(String strategyPublicId) {
    final scope = _copyScope;
    if (scope == null) return;
    _ref
        .read(strategyCopyRefresherProvider.notifier)
        .accessRevoked(strategyPublicId);
    _keep(() => _copy.deleteStrategy(scope, strategyPublicId));
  }

  void _keep(Future<void> Function() write) {
    void report(Object error, StackTrace stackTrace) =>
        AppErrorReporter.reportWarning(
          'Keeping a copy of the cloud strategy on this computer failed.',
          source: 'remote_editor',
          error: error,
          stackTrace: stackTrace,
        );
    try {
      unawaited(write().catchError(report));
    } catch (error, stackTrace) {
      report(error, stackTrace);
    }
  }
}
