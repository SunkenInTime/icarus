import 'dart:async';
import 'dart:developer';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/collab/cloud_library_copy.dart';
import 'package:icarus/collab/cloud_payload_upgrade.dart';
import 'package:icarus/collab/cloud_strategy_copy_box.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/page_changes.dart';
import 'package:icarus/collab/page_made_here.dart';
import 'package:icarus/config/drive_build.dart';
import 'package:icarus/library_store/cloud_sender.dart';
import 'package:icarus/library_store/cloud_sender_provider.dart';
import 'package:icarus/providers/collab/cloud_copy_scope_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/editor_subscriptions_provider.dart';
import 'package:icarus/providers/collab/held_page_watch.dart';
import 'package:icarus/providers/collab/strategy_copy_provider.dart';
import 'package:icarus/providers/share_link_provider.dart';
import 'package:icarus/strategy/copied_page_check.dart';
import 'package:icarus/services/cloud_usage_meter.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/live_watch.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/client_upgrade_required_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/editor_draw_source.dart';
import 'package:icarus/providers/collab/store_draw_source.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart' show StrategySource;
import 'package:icarus/strategy/strategy_page_source.dart'
    show
        NotOwnedReason,
        NotStoreOwned,
        RoleHeard,
        RoleOf,
        StoreOwned,
        storeNotOwnedProvider,
        storeOwnedProvider;
import 'package:icarus/providers/strategy_provider.dart' show strategyProvider;
import 'package:icarus_library/icarus_library.dart'
    show LibraryStore, StrategyRead;

export 'package:icarus/providers/collab/editor_draw_source.dart'
    show StorePageNotRead;

final remoteEditorSnapshotProvider =
    AsyncNotifierProvider<RemoteEditorSnapshotNotifier, RemoteEditorSnapshot?>(
  RemoteEditorSnapshotNotifier.new,
);

/// The error [remoteEditorSnapshotProvider] holds once the signed-in reader
/// has lost their access to the open strategy: the server refused a fresh
/// read of its shell (FORBIDDEN) after the reader had it open. The owner
/// removed them, or stopped sharing it. Nothing in the editor may change it
/// from then on (see currentStrategyCapabilitiesProvider), and only a read
/// that works again, or opening another strategy, clears it.
class StrategyAccessLost implements Exception {
  const StrategyAccessLost(this.strategyPublicId);

  final String strategyPublicId;

  @override
  String toString() => 'StrategyAccessLost($strategyPublicId)';
}

/// The error [remoteEditorSnapshotProvider] holds when a cloud strategy is
/// opened while the server can't answer and this computer keeps no copy of
/// it: it has to be opened online once first.
class StrategyNotKeptOffline implements Exception {
  const StrategyNotKeptOffline(this.strategyPublicId);

  final String strategyPublicId;

  @override
  String toString() => 'StrategyNotKeptOffline($strategyPublicId)';
}

final shownPageListeningProvider = StateProvider<LiveWatchState<String>>(
  (ref) => const NothingToWatch(),
);

final storePageNotReadProvider = StateProvider<StorePageNotRead?>(
  (ref) => null,
);

/// Owns the editor's bounded live read set: one shell and one active page.
///
/// Every answer it gets from the server is also written to the copy on this
/// computer (see CloudStrategyCopyStore). While the server can't answer,
/// the shell and pages come from that copy instead, marked
/// [RemoteStrategyShell.fromCopy], and the live reads that answer later
/// replace them.
class RemoteEditorSnapshotNotifier extends AsyncNotifier<RemoteEditorSnapshot?>
    implements EditorDrawHost {
  EditorDrawSource? _source;
  void Function()? _stopWaitingForOwner;
  var _handingOver = false;
  var _disposed = false;
  var _opens = 0;
  String? _opening;

  /// The page last checked for images to upload, and the assets it had.
  ({String pageId, Map<String, RemoteImageAsset> assets})? _lastReconciled;

  @override
  AsyncValue<RemoteEditorSnapshot?> get drawn => state;

  @override
  Future<RemoteEditorSnapshot?> build() async {
    ref.onDispose(() {
      _disposed = true;
      _stopWaitingForOwner?.call();
      _source?.close();
    });
    ref.listen<bool>(clientUpgradeRequiredProvider, (previous, next) {
      if (previous == true && !next) _source?.upgradeCleared();
    });
    ref.listen<bool>(authProvider.select((auth) => auth.hasActiveAuthIncident),
        (previous, next) {
      if (previous == true && !next) _source?.incidentCleared();
    });
    ref.listen<bool>(cloudOfflineProvider, (previous, next) {
      _source?.offlineChanged(before: previous, now: next);
    });
    ref.listen<CloudSender?>(cloudSenderProvider, (previous, next) {
      final source = _source;
      if (next == null || identical(previous, next)) return;
      if (source is ServerDrawSource) {
        _ownerMayHaveCleared(NotOwnedReason.storeNotReady);
        return;
      }
      if (source is! StoreDrawSource) return;
      final store = next.store.store;
      ref.read(storeOwnedProvider.notifier).rebind(store);
      source.rebind(store);
      unawaited(
          ref.read(strategyPageSessionProvider.notifier).retakeStoreBase());
    });
    return null;
  }

  String? get activeStrategyPublicId => _source?.strategyPublicId ?? _opening;
  String? get activePagePublicId => _source?.pagePublicId;

  bool answeredOnCurrentConnection(RemotePageSnapshot? page) =>
      _source?.answeredOnCurrentConnection(page) ?? false;

  StrategyRead? storeReadOf(RemoteEditorSnapshot snapshot) => switch (_source) {
        final StoreDrawSource store => store.readOf(snapshot),
        _ => null,
      };

  LibraryStore? storeOfRead(RemoteEditorSnapshot snapshot) => switch (_source) {
        final StoreDrawSource store => store.readFrom(snapshot),
        _ => null,
      };

  Future<void> openStrategy(
    String strategyPublicId, {
    String? activePagePublicId,
  }) async {
    final open = ++_opens;
    final linkView = ref.read(shareLinkViewProvider);
    _opening = strategyPublicId;
    _stopWaiting();
    _source?.close();
    _source = null;
    _lastReconciled = null;
    final waited = Stopwatch()..start();
    if (!await ref.read(strategyOpQueueProvider.notifier).moveWhenIdle(
              strategyPublicId,
              accountId: ref.read(authProvider).user?.id,
            ) ||
        _disposed ||
        open != _opens) {
      return;
    }
    _opening = null;
    AppErrorReporter.reportInfo(
      'Opening $strategyPublicId waited ${waited.elapsedMicroseconds} µs for '
      'the old queue to be idle.',
      source: 'remote_editor:open_wait',
    );
    final server = ServerDrawSource(
      this,
      strategyPublicId: strategyPublicId,
      activePagePublicId: activePagePublicId,
      linkView: linkView,
    );
    _source = server;
    final offline = server.serverCannotAnswer;
    if (offline) {
      loading(server);
    } else {
      await server.read();
    }
    if (!_stillOpening(server, strategyPublicId)) return;
    final heard = await _roleHeard(server, strategyPublicId, offline: offline);
    if (!_stillOpening(server, strategyPublicId)) return;
    await ref.read(strategyOpQueueProvider.notifier).writesIdle;
    if (!_stillOpening(server, strategyPublicId)) return;
    final ownership = switch (heard) {
      final heard? => ref
          .read(storeOwnedProvider.notifier)
          .decide(strategyPublicId, heard: heard),
      null => null,
    };
    if (ownership case final StoreOwned owned) {
      await _handOver(server, owned);
      return;
    }
    if (offline) await server.read();
    if (ownership case NotStoreOwned(:final reason)
        when _stillOpening(server, strategyPublicId)) {
      _waitForOwner(reason);
    }
    await server.watch();
  }

  Future<RoleHeard?> _roleHeard(
    ServerDrawSource server,
    String strategyPublicId, {
    required bool offline,
  }) async {
    final heard = offline ? null : state.valueOrNull?.shell;
    if (offline || (heard?.fromCopy ?? false)) {
      return ref
          .read(storeOwnedProvider.notifier)
          .savedRoleOf(strategyPublicId);
    }
    if (heard == null || heard.header.publicId != strategyPublicId) {
      return null;
    }
    return RoleOf(heard.header.role);
  }

  Future<void> _handOver(ServerDrawSource server, StoreOwned owned) async {
    final store = StoreDrawSource(
      this,
      store: owned.store,
      reader: owned.reader,
      strategyPublicId: owned.strategyId,
      activePagePublicId: server.pagePublicId,
    );
    server.close();
    _source = store;
    await store.watch();
  }

  void _waitForOwner(NotOwnedReason reason) {
    if (reason == NotOwnedReason.draining) {
      _stopWaitingForOwner = ref
          .read(oldOutboxWorkProvider)
          .changes(() => _ownerMayHaveCleared(NotOwnedReason.draining));
    }
  }

  void _stopWaiting() {
    _stopWaitingForOwner?.call();
    _stopWaitingForOwner = null;
  }

  void _ownerMayHaveCleared(NotOwnedReason cleared) {
    final server = _source;
    final strategyPublicId = server?.strategyPublicId;
    if (_handingOver ||
        ref.read(oldPathTakesEditsProvider) ||
        server is! ServerDrawSource ||
        strategyPublicId == null ||
        ref.read(storeOwnedProvider) != null) {
      return;
    }
    final waiting = ref.read(storeNotOwnedProvider);
    if (waiting == null ||
        waiting.strategyId != strategyPublicId ||
        waiting.reason != cleared) {
      return;
    }
    final blocked = switch (cleared) {
      NotOwnedReason.draining => ref
          .read(strategyOpQueueProvider.notifier)
          .holdsWorkFor(strategyPublicId,
              accountId: ref.read(authProvider).user?.id),
      NotOwnedReason.storeNotReady => ref.read(cloudSenderProvider) == null,
      NotOwnedReason.notOnThisDevice ||
      NotOwnedReason.linkView ||
      NotOwnedReason.cannotEdit =>
        true,
    };
    if (blocked) return;
    _handingOver = true;
    unawaited(_handOverOnceClear(server, strategyPublicId)
        .whenComplete(() => _handingOver = false));
  }

  Future<void> _handOverOnceClear(
    ServerDrawSource server,
    String strategyPublicId,
  ) async {
    bool stillShown() =>
        !_disposed &&
        identical(_source, server) &&
        ref.read(storeOwnedProvider) == null;
    await ref.read(strategyOpQueueProvider.notifier).writesIdle;
    if (!stillShown()) return;
    final heard = await _roleHeard(
      server,
      strategyPublicId,
      offline: server.serverCannotAnswer,
    );
    if (heard == null || !stillShown()) return;
    switch (ref
        .read(storeOwnedProvider.notifier)
        .decide(strategyPublicId, heard: heard)) {
      case final StoreOwned owned:
        _stopWaiting();
        await _handOver(server, owned);
        final open = ref.container.read(strategyProvider);
        if (_disposed ||
            !open.isOpen ||
            open.strategyId != strategyPublicId ||
            ref.read(storeOwnedProvider)?.strategyId != strategyPublicId) {
          return;
        }
        await ref.container
            .read(strategyPageSessionProvider.notifier)
            .initializeForStrategy(
              strategyId: strategyPublicId,
              source: StrategySource.cloud,
              selectFirstPageIfNeeded: true,
              preferredPageId:
                  ref.container.read(strategyPageSessionProvider).activePageId,
            );
      case NotStoreOwned():
    }
  }

  bool _stillOpening(ServerDrawSource server, String strategyPublicId) =>
      identical(_source, server) && server.strategyPublicId == strategyPublicId;

  Future<RemotePageSnapshot> fetchPage(String pagePublicId) =>
      (_source ?? (throw StateError('No cloud strategy is open.')))
          .fetchPage(pagePublicId);

  Future<RemotePageSnapshot?> setActivePage(
    String? pagePublicId, {
    RemotePageSnapshot? fetched,
  }) async =>
      _source == null
          ? state.valueOrNull?.activePage
          : await _source!.setActivePage(pagePublicId, fetched: fetched);

  void showFetchedPage(RemotePageSnapshot fetched) =>
      _source?.showFetchedPage(fetched);

  Future<void> watchShownPage() async => _source?.watchShownPage();

  Future<void> refresh() async => _source?.refresh();

  Future<void> showRestoredPage(String pagePublicId) async =>
      _source?.showRestoredPage(pagePublicId);

  void clear() {
    _opens++;
    _opening = null;
    _stopWaiting();
    _source?.close();
    _source = null;
    _lastReconciled = null;
    unawaited(ref.read(strategyOpQueueProvider.notifier).moveWhenIdle(
          null,
          accountId: ref.read(authProvider).user?.id,
        ));
    state = const AsyncData(null);
  }

  @override
  void loading(EditorDrawSource from) {
    if (_disposed || !identical(from, _source)) return;
    state = const AsyncLoading();
  }

  @override
  void draw(EditorDrawSource from, RemoteEditorSnapshot? snapshot) {
    if (_disposed || !identical(from, _source)) return;
    state = AsyncData(snapshot);
  }

  @override
  void tell(EditorDrawSource from, EditorOutcome outcome) {
    if (_disposed || !identical(from, _source)) return;
    switch (outcome) {
      case AccessLost(:final strategyPublicId, :final stackTrace):
        state = AsyncError(StrategyAccessLost(strategyPublicId), stackTrace);
      case NotKeptOffline(:final strategyPublicId, :final stackTrace):
        state =
            AsyncError(StrategyNotKeptOffline(strategyPublicId), stackTrace);
      case ReadFailed(:final error, :final stackTrace):
        // A read that failed for another reason (offline, say) says nothing
        // about access already confirmed gone.
        if (state.error is StrategyAccessLost) return;
        state = AsyncError(error, stackTrace);
    }
  }

  @override
  void signInNeeded(
    Object error,
    StackTrace? stackTrace, {
    required String source,
  }) =>
      unawaited(ref.read(authProvider.notifier).reportConvexUnauthenticated(
            source: source,
            error: error,
            stackTrace: stackTrace,
          ));

  @override
  bool updateRequired(Object error) =>
      ref.read(clientUpgradeRequiredProvider.notifier).noteError(error);

  @override
  void listening(EditorDrawSource from, LiveWatchState<String> state) {
    if (_disposed || !identical(from, _source)) return;
    ref.read(shownPageListeningProvider.notifier).state = state;
  }

  @override
  void notRead(StorePageNotRead? notRead) {
    if (_disposed) return;
    ref.read(storePageNotReadProvider.notifier).state = notRead;
  }

  @override
  void reconcilePageMedia(String? strategyPublicId, RemotePageSnapshot page) {
    if (!_shouldReconcilePageMedia(page)) return;
    if (strategyPublicId == null) return;
    unawaited(
      ref.read(cloudMediaUploadQueueProvider.notifier).reconcilePageMedia(
            strategyPublicId: strategyPublicId,
            placedImages: _imagesOn(page),
            assetsById: page.assetsById,
          ),
    );
  }

  /// The images [page] places, as the server has them. Not the canvas's:
  /// a page switch reads the next page while the canvas still shows the one
  /// it leaves, whose pictures the next page's assets don't list.
  static List<PlacedImage> _imagesOn(RemotePageSnapshot page) {
    final images = <PlacedImage>[];
    for (final element in page.elements) {
      if (element.elementType != 'image' || element.deleted) continue;
      try {
        images.add(PlacedImage.fromJson(element.decodedPayload()));
      } catch (_) {
        // The editor skips a malformed image too, so it has nothing to send.
      }
    }
    return images;
  }

  /// Whether [page] needs checking: it is another page than the one last
  /// checked, or its assets changed since.
  bool _shouldReconcilePageMedia(RemotePageSnapshot page) {
    final pageId = page.page.publicId;
    final next = page.assetsById;
    final previous = _lastReconciled;
    if (previous != null &&
        previous.pageId == pageId &&
        previous.assets.length == next.length) {
      var same = true;
      for (final entry in next.entries) {
        final old = previous.assets[entry.key];
        if (old == null ||
            old.publicId != entry.value.publicId ||
            old.url != entry.value.url ||
            old.uploadStatus != entry.value.uploadStatus) {
          same = false;
          break;
        }
      }
      if (same) return false;
    }
    _lastReconciled = (pageId: pageId, assets: Map.unmodifiable(next));
    return true;
  }
}

final class ServerDrawSource implements EditorDrawSource {
  ServerDrawSource(
    this._host, {
    required String strategyPublicId,
    String? activePagePublicId,
    ShareLinkView? linkView,
  }) {
    _activeStrategyPublicId = strategyPublicId;
    _showPage(activePagePublicId);
    linkView ??= ref.read(shareLinkViewProvider);
    _shareToken =
        linkView?.strategyPublicId == strategyPublicId ? linkView!.token : null;
  }

  final EditorDrawHost _host;

  Ref get ref => _host.ref;

  AsyncValue<RemoteEditorSnapshot?> get state => _host.drawn;

  String? _activeStrategyPublicId;
  String? _activePagePublicId;
  var _closed = false;

  @override
  String? get strategyPublicId => _activeStrategyPublicId;

  @override
  String? get pagePublicId => _activePagePublicId;

  /// The share link the open strategy is read through, when the reader has
  /// no access of their own (see [shareLinkViewProvider]).
  String? _shareToken;
  StreamSubscription<RemoteStrategyShell>? _shellSubscription;
  late final _pageWatch = LiveWatch<String, RemotePageSnapshot>(
    start: _watchPage,
    onValue: _heardPage,
    onError: _pageWatchAnswered,
    isGoneOrRefused: (error) =>
        isTypedConvexNotFoundError(error) ||
        isTypedConvexForbiddenError(error) ||
        isShareLinkRevokedError(error),
    onGoneOrRefused: (_, __) => _askTheShell(),
    report: _pageWatchSaid,
    onState: (watching) => _host.listening(this, watching),
  );
  Timer? _refreshDebounce;
  int _pageEpoch = 0;

  /// Bumped by every read of the shell and page, and by a page selection:
  /// a read that finishes after a newer one started changes nothing.
  int _readEpoch = 0;
  Future<void>? _firstRead;

  /// The connection each page answer was received on (see
  /// StrategyOpQueueNotifier.liveStamp), keyed by the answer itself:
  /// [_receivedDisconnected] for one received while disconnected.
  final Expando<int> _receivedOn = Expando('receivedOn');

  /// Never a connection's stamp, which counts disconnects from zero.
  static const _receivedDisconnected = -1;

  /// Whether [page] is a live server answer received on the connection that
  /// is up now: none since its connection dropped, and none from this
  /// computer's copy. Work made on a page drawn from anything else keeps its
  /// conflict check when sent (see StrategyOp.forSend).
  @override
  bool answeredOnCurrentConnection(RemotePageSnapshot? page) {
    if (page == null || page.fromCopy) return false;
    final receivedOn = _receivedOn[page];
    return receivedOn != null && receivedOn == _connectionStamp;
  }

  int? get _connectionStamp =>
      ref.read(strategyOpQueueProvider.notifier).liveStamp;

  /// Records that [page] was received now, or keeps when it was first
  /// received: a read of a page watched in slices hands back the very answer
  /// the watch delivered (see ConvexStrategyRepository.fetchPageSnapshot),
  /// and it came on that delivery's connection, not this read's.
  RemotePageSnapshot _received(RemotePageSnapshot page) {
    if (!page.fromCopy) {
      _receivedOn[page] ??= _connectionStamp ?? _receivedDisconnected;
    }
    return page;
  }

  @override
  void upgradeCleared() => unawaited(refresh());

  @override
  void incidentCleared() => unawaited(refresh());

  @override
  void offlineChanged({required bool? before, required bool now}) {
    if (before != true || now) return;
    _pageWatch.online();
    if (_showsCopy) unawaited(refresh());
  }

  bool get serverCannotAnswer => _keepsCopy && _serverCannotAnswer;

  bool get _showsCopy {
    final current = state.valueOrNull;
    return current != null &&
        (current.shell.fromCopy || (current.activePage?.fromCopy ?? false));
  }

  Future<void> read() async {
    final strategyPublicId = _activeStrategyPublicId;
    if (strategyPublicId == null) return;
    _host.loading(this);

    if (serverCannotAnswer) {
      if (!_showCopy(strategyPublicId)) {
        _host.tell(this, NotKeptOffline(strategyPublicId, StackTrace.current));
      }
    } else {
      final reading = _firstRead = _refreshFromServer();
      await reading;
      if (identical(_firstRead, reading)) _firstRead = null;
    }
  }

  @override
  Future<void> watch() async {
    final strategyPublicId = _activeStrategyPublicId;
    if (strategyPublicId == null) return;
    _startShellSubscription(strategyPublicId);
    _watchShownPage();
    final opened = state.valueOrNull;
    if (opened != null && !opened.shell.fromCopy && _copyScope != null) {
      ref
          .read(strategyCopyRefresherProvider.notifier)
          .keepOpenedStrategy(strategyPublicId);
    }
  }

  /// Reads [pagePublicId] of the open strategy without making it the active
  /// page, so a page the server can't send leaves the active one as it was.
  /// Throws when the page can't be read: at once while the connection is
  /// down, rather than after the read's timeout.
  @override
  Future<RemotePageSnapshot> fetchPage(String pagePublicId) async {
    final strategyPublicId = _activeStrategyPublicId;
    if (strategyPublicId == null) {
      throw StateError('No cloud strategy is open.');
    }
    final shell = _shellOf(strategyPublicId);
    final madeHere = shell == null
        ? null
        : _pageMadeHere(strategyPublicId, shell, pagePublicId);
    if (madeHere != null) return madeHere;
    // Without a copy, as before there was one: no wait for the read to time
    // out while the connection is down.
    if (!_keepsCopy && !ref.read(convexConnectionSnapshotProvider)) {
      throw StateError('Offline: page $pagePublicId was not read.');
    }
    try {
      return await _readPage(strategyPublicId, pagePublicId);
    } catch (error, stackTrace) {
      if (_readsAsSignedIn && isConvexUnauthenticatedError(error)) {
        _host.signInNeeded(error, stackTrace,
            source: 'remote_editor:page_fetch');
      } else {
        _host.updateRequired(error);
      }
      rethrow;
    }
  }

  /// Makes [pagePublicId] the active page and reads it, unless [fetched]
  /// already holds it (see [fetchPage]).
  @override
  Future<RemotePageSnapshot?> setActivePage(
    String? pagePublicId, {
    RemotePageSnapshot? fetched,
  }) async {
    final strategyPublicId = _activeStrategyPublicId;
    if (strategyPublicId == null || pagePublicId == _activePagePublicId) {
      return state.valueOrNull?.activePage;
    }

    _showPage(pagePublicId);
    _readEpoch += 1;
    final epoch = ++_pageEpoch;

    final current = state.valueOrNull;
    if (current != null) {
      _host.draw(this, current.copyWith(clearActivePage: true));
    }
    if (pagePublicId == null) return null;

    try {
      final page = fetched != null && fetched.page.publicId == pagePublicId
          ? fetched
          : await _readPage(strategyPublicId, pagePublicId);
      if (epoch != _pageEpoch || pagePublicId != _activePagePublicId) {
        return null;
      }
      _replacePage(page);
      _watchShownPage();
      return state.valueOrNull?.activePage;
    } catch (error, stackTrace) {
      // A newer selection or read took over; its outcome stands.
      if (epoch != _pageEpoch || pagePublicId != _activePagePublicId) {
        return null;
      }
      _handleReadError(
        source: 'remote_editor:page_refresh',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  @override
  void showFetchedPage(RemotePageSnapshot fetched) {
    _showPage(fetched.page.publicId);
    _readEpoch += 1;
    _pageEpoch += 1;
    _replacePage(fetched);
  }

  @override
  Future<void> watchShownPage() async => _watchShownPage();

  @override
  Future<void> refresh() async {
    final strategyPublicId = _activeStrategyPublicId;
    if (strategyPublicId == null) return;
    if (_firstRead case final reading?) return reading;
    await _refreshFromServer();
    if (!_closed) _watchShownPage();
  }

  /// Shows [pagePublicId], which the server has just restored from its
  /// trash, and watches it: read fresh along with the shell, since the shell
  /// last watched may not list it yet.
  @override
  Future<void> showRestoredPage(String pagePublicId) async {
    if (_activeStrategyPublicId == null) return;
    _showPage(pagePublicId);
    await refresh();
  }

  /// The pages of [shell] that can open, in the order the pages bar lists
  /// them: this device's page changes drawn over the shell's, without a
  /// page deleted here whose delete has not landed (it is gone from the
  /// list, and must not open for editing) or one not on the server yet.
  List<String> _pagesToOpen(RemoteStrategyShell shell) {
    final queue = ref.read(strategyOpQueueProvider.notifier);
    final listed = drawPages(
      shell.pages,
      queue.pageChangesToDraw(
          RemoteEditorSnapshot(shell: shell, activePage: null)),
    );
    return [
      for (final page in listed)
        if (page.opens) page.publicId,
    ];
  }

  /// Whether [pageId] of [shell] can open (see [_pagesToOpen]): a page of
  /// the shell, or one this computer made that the shell does not list yet
  /// (see [_madeHere]), unless it was deleted here.
  bool _opens(RemoteStrategyShell shell, String pageId) =>
      (shell.pages.any((page) => page.publicId == pageId) ||
          _madeHere(shell, pageId) != null) &&
      !ref.read(strategyOpQueueProvider.notifier).isDeletedHere(pageId);

  /// [pageId] when this device added it with nothing for the server to
  /// copy (see page_made_here.dart) and [shell] does not list it: its add is
  /// still waiting, or landed after [shell] was read. With the add, the
  /// page as the pages bar draws it, and its place there. A page the server
  /// is to copy holds nothing here, so it opens once the server has it.
  ({PageAddOp add, DrawnPage drawn, int index})? _madeHere(
    RemoteStrategyShell shell,
    String pageId,
  ) {
    if (shell.pages.any((page) => page.publicId == pageId)) return null;
    final queue = ref.read(strategyOpQueueProvider.notifier);
    final changes = queue.pageChangesToDraw(
      RemoteEditorSnapshot(shell: shell, activePage: null),
    );
    final add = changes
        .whereType<PageAddOp>()
        .where((add) => add.pagePublicId == pageId)
        .lastOrNull;
    if (add == null) return null;
    final drawn = drawPages(shell.pages, changes);
    final index = drawn.indexWhere((page) => page.publicId == pageId);
    if (index < 0 || !drawn[index].madeHere) return null;
    return (add: add, drawn: drawn[index], index: index);
  }

  /// [pageId] as this computer shows it while the server does not have it
  /// (see pageMadeHere), or null when [shell] lists it or it was not made
  /// here. Its pictures are the ones the strategy's other pages show: a
  /// copy shows its original's.
  RemotePageSnapshot? _pageMadeHere(
    String strategyPublicId,
    RemoteStrategyShell shell,
    String pageId,
  ) {
    final made = _madeHere(shell, pageId);
    if (made == null) return null;
    final assets = <String, RemoteImageAsset>{};
    final scope = _copyScope;
    if (scope != null) {
      for (final page in shell.pages) {
        final kept = _copy.readPage(scope, strategyPublicId, page.publicId);
        if (kept != null) assets.addAll(kept.assetsById);
      }
    }
    final shown = state.valueOrNull;
    if (shown != null && shown.header.publicId == strategyPublicId) {
      assets.addAll(shown.assetsById);
    }
    return pageMadeHere(
      strategyPublicId: strategyPublicId,
      add: made.add,
      drawn: made.drawn,
      sortIndex: made.index,
      assetsById: assets,
    );
  }

  RemoteStrategyShell? _shellOf(String strategyPublicId) {
    final current = state.valueOrNull;
    return current != null && current.header.publicId == strategyPublicId
        ? current.shell
        : null;
  }

  /// The page a strategy opens on when the one asked for can't: the first
  /// the pages bar lists.
  String? _firstPageToOpen(RemoteStrategyShell shell) =>
      _pagesToOpen(shell).firstOrNull ?? shell.pages.firstOrNull?.publicId;

  @override
  void close() {
    _closed = true;
    _readEpoch += 1;
    _activeStrategyPublicId = null;
    _showPage(null);
    _shareToken = null;
    _disposeSubscriptions();
  }

  Future<void> _refreshFromServer() async {
    final strategyPublicId = _activeStrategyPublicId;
    if (strategyPublicId == null) return;
    if (ref.read(authProvider).hasActiveAuthIncident) {
      _host.draw(this, null);
      return;
    }

    final epoch = ++_readEpoch;
    var shellRead = false;
    try {
      final subscriptions = ref.read(editorSubscriptionsProvider);
      final scope = _copyScope;
      final shellAskedAt = DateTime.now();
      final shell = await subscriptions.readShell(
        strategyPublicId,
        shareToken: _shareToken,
      );
      shellRead = true;
      _keepShell(shell, askedAt: shellAskedAt, scope: scope);
      if (epoch != _readEpoch || _holdsNewerShell(shell)) return;
      var pageId = _activePagePublicId;
      if (pageId == null || !_opens(shell, pageId)) {
        pageId = _firstPageToOpen(shell);
      }
      final pageAskedAt = DateTime.now();
      final read = pageId == null
          ? null
          : _pageMadeHere(strategyPublicId, shell, pageId) ??
              _received(await subscriptions.readPage(
                strategyPublicId: strategyPublicId,
                pagePublicId: pageId,
                shareToken: _shareToken,
              ));
      if (read != null) _keepPage(read, askedAt: pageAskedAt, scope: scope);
      final page = read == null ? null : _upgraded(read, shell.header.mapData);
      if (epoch != _readEpoch || _holdsNewerShell(shell)) return;
      _showPage(pageId);
      _host.draw(this, RemoteEditorSnapshot(shell: shell, activePage: page));
      if (page != null) _host.reconcilePageMedia(strategyPublicId, page);
    } catch (error, stackTrace) {
      if (epoch != _readEpoch) return;
      if (!shellRead && _refusesOpenStrategy(error, strategyPublicId)) {
        log('Access to strategy $strategyPublicId was removed',
            name: 'remote_editor', error: error, stackTrace: stackTrace);
        _disposeSubscriptions();
        _forgetCopy(strategyPublicId);
        _host.tell(this, AccessLost(strategyPublicId, stackTrace));
        return;
      }
      if (_keepsCopy &&
          isConvexReadUnanswered(error) &&
          _activeStrategyPublicId == strategyPublicId) {
        _reportWarning(
          'Reading the open cloud strategy failed; showing the copy kept '
          'on this computer.',
          source: 'remote_editor',
          error: error,
          stackTrace: stackTrace,
        );
        if (_showCopy(strategyPublicId)) return;
        if (state.valueOrNull == null && state.error is! StrategyAccessLost) {
          _host.tell(this, NotKeptOffline(strategyPublicId, stackTrace));
          return;
        }
      }
      _handleReadError(
        source: 'remote_editor:refresh',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Whether [error], from a fresh read of the shell, means the signed-in
  /// reader cannot open [strategyPublicId], the strategy the editor is on:
  /// they lost it while it was open, or are opening one they lost (the
  /// library sends them to review its unsent work). A share link's refusals
  /// are the link's (see [_readsAsSignedIn]).
  bool _refusesOpenStrategy(Object error, String strategyPublicId) {
    return isTypedConvexForbiddenError(error) &&
        _shareToken == null &&
        ref.read(authProvider).isAuthenticated &&
        _activeStrategyPublicId == strategyPublicId;
  }

  /// Whether the shell held is newer than [shell]: a page just restored, say.
  /// An older shell arriving late, from a read or the live one, must not
  /// undo it.
  bool _holdsNewerShell(RemoteStrategyShell shell) {
    final current = state.valueOrNull;
    return current != null &&
        current.header.publicId == shell.header.publicId &&
        shell.header.revision < current.header.revision;
  }

  void _startShellSubscription(String strategyPublicId) {
    unawaited(_shellSubscription?.cancel());
    final scope = _copyScope;
    _shellSubscription = ref
        .read(editorSubscriptionsProvider)
        .shell(strategyPublicId, shareToken: _shareToken)
        .listen(
      (shell) {
        _keepShell(shell, askedAt: DateTime.now(), scope: scope);
        if (_closed || ref.read(authProvider).hasActiveAuthIncident) return;
        final current = state.valueOrNull;
        if (_holdsNewerShell(shell)) return;
        _host.draw(
          this,
          RemoteEditorSnapshot(shell: shell, activePage: current?.activePage),
        );
        final activePageId = _activePagePublicId;
        if (activePageId != null && !_opens(shell, activePageId)) {
          unawaited(setActivePage(_firstPageToOpen(shell)));
        } else if ((current?.activePage?.madeHere ?? false) &&
            shell.pages.any((page) => page.publicId == activePageId)) {
          // The add of the page on screen landed: it is read, and watched,
          // from the server from now on.
          unawaited(refresh());
        }
      },
      onError: (Object error, StackTrace stackTrace) =>
          _handleSubscriptionError(
        source: 'remote_editor:shell_subscription',
        error: error,
        stackTrace: stackTrace,
      ),
    );
  }

  void _showPage(String? pagePublicId) {
    if (pagePublicId == _activePagePublicId) return;
    _activePagePublicId = pagePublicId;
    _pageWatch.show(null);
  }

  void _watchShownPage() {
    final pageId = _activePagePublicId;
    final snapshot = state.valueOrNull;
    final shown = snapshot?.activePage;
    final nothingToWatch = pageId == null ||
        _closed ||
        shown == null ||
        shown.page.publicId != pageId ||
        (shown.madeHere &&
            !snapshot!.shell.pages.any((page) => page.publicId == pageId));
    _pageWatch.show(nothingToWatch ? null : pageId);
  }

  Stream<RemotePageSnapshot> _watchPage(String pagePublicId) {
    final strategyPublicId = _activeStrategyPublicId;
    if (strategyPublicId == null) {
      throw StateError('No cloud strategy is open.');
    }
    final shown = state.valueOrNull?.activePage;
    CloudUsageMeter.instance.pageWatched(
      shown != null && shown.page.publicId == pagePublicId
          ? shown.elements.length + shown.lineups.length
          : 0,
    );
    final scope = _copyScope;
    final watch = ref.read(editorSubscriptionsProvider).page(
          strategyPublicId: strategyPublicId,
          pagePublicId: pagePublicId,
          shareToken: _shareToken,
        );
    return (driveBuild ? HeldPageWatch.of(watch, pagePublicId) : watch)
        .map((page) {
      _keepPage(page, askedAt: DateTime.now(), scope: scope);
      return page;
    });
  }

  bool _heardPage(String pagePublicId, RemotePageSnapshot page) {
    if (_activePagePublicId != pagePublicId ||
        state.valueOrNull == null ||
        ref.read(authProvider).hasActiveAuthIncident) {
      return false;
    }
    _replacePage(_received(page));
    return true;
  }

  void _pageWatchSaid(String what, Object? error) {
    if (error == null) {
      AppErrorReporter.reportWarning(what,
          source: 'remote_editor:page_subscription');
      return;
    }
    _reportWarning(what,
        source: 'remote_editor:page_subscription', error: error);
  }

  void _pageWatchAnswered(String pagePublicId, Object error) {
    if (_readsAsSignedIn && isConvexUnauthenticatedError(error)) {
      _host.signInNeeded(error, StackTrace.current,
          source: 'remote_editor:page_subscription');
      return;
    }
    _host.updateRequired(error);
  }

  /// Whether reads would go unanswered right now, so the copy is read
  /// rather than waiting for them to time out.
  bool get _serverCannotAnswer {
    if (ref.read(cloudOfflineProvider)) return true;
    try {
      return !ref.read(convexConnectionSnapshotProvider);
    } catch (_) {
      return false;
    }
  }

  /// The copy this reader keeps, or null when there is none to read or
  /// write: signed out, or reading through a share link.
  CloudCopyScope? get _copyScope =>
      _shareToken == null ? ref.read(cloudCopyScopeProvider) : null;

  CloudStrategyCopyStore get _copy => ref.read(cloudStrategyCopyStoreProvider);

  /// Whether this reader has a copy to fall back on. Where it doesn't (web,
  /// a share link, a run without cloud), every read goes to the server
  /// exactly as before the copy existed.
  bool get _keepsCopy =>
      _copyScope != null && _copy is! UnavailableCloudStrategyCopyStore;

  /// [pagePublicId] of the open strategy, read live, or from the copy when
  /// the server can't answer. Throws when neither has it. Without a copy it
  /// is always read live.
  Future<RemotePageSnapshot> _readPage(
    String strategyPublicId,
    String pagePublicId,
  ) async {
    final shell = _shellOf(strategyPublicId);
    final madeHere = shell == null
        ? null
        : _pageMadeHere(strategyPublicId, shell, pagePublicId);
    if (madeHere != null) return madeHere;
    if (_keepsCopy && _serverCannotAnswer) {
      return _keptPage(strategyPublicId, pagePublicId) ??
          (throw StateError('Offline: page $pagePublicId was not read.'));
    }
    try {
      final scope = _copyScope;
      final askedAt = DateTime.now();
      final page = await ref.read(editorSubscriptionsProvider).readPage(
            strategyPublicId: strategyPublicId,
            pagePublicId: pagePublicId,
            shareToken: _shareToken,
          );
      _keepPage(page, askedAt: askedAt, scope: scope);
      return _received(page);
    } catch (error) {
      if (_keepsCopy && isConvexReadUnanswered(error)) {
        final kept = _keptPage(strategyPublicId, pagePublicId);
        if (kept != null) return kept;
      }
      rethrow;
    }
  }

  /// [pagePublicId] as the copy keeps it, if it keeps all of it in a form
  /// this build can draw (see [copiedPageIsDrawable]).
  RemotePageSnapshot? _keptPage(String strategyPublicId, String pagePublicId) {
    final scope = _copyScope;
    if (scope == null) return null;
    final page = _copy.readPage(scope, strategyPublicId, pagePublicId);
    return page != null && copiedPageIsDrawable(page) ? page : null;
  }

  /// Shows [strategyPublicId] from the copy: its shell and the active page,
  /// or its first kept page when the active one is not kept. False, changing
  /// nothing, when the copy can't show it.
  bool _showCopy(String strategyPublicId) {
    final scope = _copyScope;
    if (scope == null) return false;
    final shell = _copy.readShell(scope, strategyPublicId);
    if (shell == null) return false;
    final wanted = _activePagePublicId;
    RemotePageSnapshot? page;
    if (wanted != null && _opens(shell, wanted)) {
      page = _pageMadeHere(strategyPublicId, shell, wanted) ??
          _keptPage(strategyPublicId, wanted);
    }
    for (final candidate in _pagesToOpen(shell)) {
      if (page != null) break;
      page = _pageMadeHere(strategyPublicId, shell, candidate) ??
          _keptPage(strategyPublicId, candidate);
    }
    if (page == null) return false;
    _showPage(page.page.publicId);
    final shown = upgradeRemotePageSnapshot(page, shell.header.mapData);
    _host.draw(this, RemoteEditorSnapshot(shell: shell, activePage: shown));
    _host.reconcilePageMedia(strategyPublicId, shown);
    return true;
  }

  /// Keeps [shell] under [scope], the one its read was asked under (see
  /// [CloudCopyScope]): the store refuses it once that session has ended.
  void _keepShell(
    RemoteStrategyShell shell, {
    required DateTime askedAt,
    required CloudCopyScope? scope,
  }) {
    final answer = shell.serverAnswer;
    if (answer == null || scope == null) return;
    _keep(() => _copy.writeShell(
          scope,
          answer,
          askedAt: askedAt,
          arrivedAt: DateTime.now(),
        ));
  }

  void _keepPage(
    RemotePageSnapshot page, {
    required DateTime askedAt,
    required CloudCopyScope? scope,
  }) {
    final answer = page.serverAnswer;
    if (answer == null || scope == null) return;
    _keep(() => _copy.writePage(
          scope,
          page.page.strategyPublicId,
          answer,
          askedAt: askedAt,
          arrivedAt: DateTime.now(),
        ));
  }

  void _forgetCopy(String strategyPublicId) {
    final scope = _copyScope;
    if (scope == null) return;
    _keep(() => _copy.deleteStrategy(scope, strategyPublicId));
  }

  /// The copy is a cache: a write that fails is logged and the editor goes
  /// on.
  void _keep(Future<void> Function() write) {
    void report(Object error, StackTrace stackTrace) => _reportWarning(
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

  void _replacePage(RemotePageSnapshot page) {
    final current = state.valueOrNull;
    if (current == null || page.page.publicId != _activePagePublicId) return;
    _host.draw(
      this,
      current.copyWith(activePage: _upgraded(page, current.header.mapData)),
    );
    _host.reconcilePageMedia(_activeStrategyPublicId, page);
  }

  /// [page] as this build draws it, received when [page] was.
  RemotePageSnapshot _upgraded(RemotePageSnapshot page, String mapData) {
    final upgraded = upgradeRemotePageSnapshot(page, mapData);
    final receivedOn = _receivedOn[page];
    if (receivedOn != null) _receivedOn[upgraded] = receivedOn;
    return upgraded;
  }

  void _handleReadError({
    required String source,
    required Object error,
    required StackTrace stackTrace,
  }) {
    if (_readsAsSignedIn && isConvexUnauthenticatedError(error)) {
      _host.signInNeeded(error, stackTrace, source: source);
      _host.draw(this, null);
      return;
    }
    _host.updateRequired(error);
    _reportWarning(
      'Reading the open cloud strategy failed.',
      source: 'remote_editor:$source',
      error: error,
      stackTrace: stackTrace,
    );
    // A read that failed for another reason (offline, say) says nothing
    // about access already confirmed gone.
    _host.tell(this, ReadFailed(error, stackTrace));
  }

  /// Writes a failed read to the debug report with the share link's code
  /// taken out: a viewer reads with it, and a server error can quote the
  /// arguments it was sent.
  void _reportWarning(
    String message, {
    required String source,
    required Object error,
    StackTrace? stackTrace,
  }) {
    final token = _shareToken;
    String redact(Object? text) => token == null || token.isEmpty
        ? '$text'
        : '$text'.replaceAll(token, '<link code>');
    AppErrorReporter.reportWarning(
      message,
      source: source,
      error: redact(error),
      stackTrace:
          stackTrace == null ? null : StackTrace.fromString(redact(stackTrace)),
    );
  }

  void _handleSubscriptionError({
    required String source,
    required Object error,
    StackTrace? stackTrace,
  }) {
    if (_readsAsSignedIn && isConvexUnauthenticatedError(error)) {
      _host.signInNeeded(error, stackTrace, source: source);
      return;
    }
    _reportWarning(
      'Watching the open cloud strategy for changes failed.',
      source: 'remote_editor:$source',
      error: error,
      stackTrace: stackTrace,
    );
    // A read again would be refused again; the sync button says why.
    if (_host.updateRequired(error)) {
      return;
    }
    // Offline on the copy: coming back online reads again.
    if (_serverCannotAnswer && _showsCopy) return;
    _askTheShell();
  }

  void _askTheShell() {
    _refreshDebounce?.cancel();
    _refreshDebounce = Timer(
      const Duration(milliseconds: 120),
      () => unawaited(refresh()),
    );
  }

  /// Whether a refused read means the session broke. A signed-out reader on
  /// a share link has no session to repair: their refusals are the link's
  /// (disabled, or never theirs), and the editor shows those itself.
  bool get _readsAsSignedIn =>
      _shareToken == null || ref.read(authProvider).isAuthenticated;

  void _disposeSubscriptions() {
    _refreshDebounce?.cancel();
    _refreshDebounce = null;
    _pageEpoch += 1;
    unawaited(_shellSubscription?.cancel());
    _shellSubscription = null;
    _pageWatch.close();
  }
}
