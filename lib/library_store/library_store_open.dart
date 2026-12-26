import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/library_rows/page_items.dart';
import 'package:icarus/library_store/library_store_sqlite.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/services/browser_url.dart' show reloadBrowserPage;
import 'package:icarus_library/icarus_library.dart';
import 'package:path/path.dart' as path;

File libraryStoreFile(String hiveDirectory) =>
    File(path.join(hiveDirectory, 'library_store', 'library.sqlite'));

const webLibraryStoreName = 'icarus-library';

StorePlace? storePlaceOf(String? hiveDirectory) => kIsWeb
    ? const StoreDatabase(webLibraryStoreName)
    : switch (hiveDirectory) {
        final String directory => StoreFile(libraryStoreFile(directory)),
        null => null,
      };

sealed class StorePlace {
  const StorePlace();
}

final class StoreFile extends StorePlace {
  const StoreFile(this.file);

  final File file;

  @override
  String toString() => file.path;
}

final class StoreDatabase extends StorePlace {
  const StoreDatabase(this.name);

  final String name;

  @override
  String toString() => 'the browser database $name';
}

sealed class LibraryStoreState {
  const LibraryStoreState();
}

final class LibraryStoreOff extends LibraryStoreState {
  const LibraryStoreOff();
}

final class LibraryStoreOpening extends LibraryStoreState {
  const LibraryStoreOpening(this.place, {this.retryingAfter});

  final StorePlace place;
  final LibraryStoreOpened? retryingAfter;
}

final class LibraryStoreClosed extends LibraryStoreState {
  const LibraryStoreClosed(this.released);

  final Releasing released;
}

sealed class LibraryStoreOpened extends LibraryStoreState {
  const LibraryStoreOpened(this.place);

  final StorePlace place;
}

final class LibraryStoreReady extends LibraryStoreOpened {
  const LibraryStoreReady(
    super.place,
    this.store,
    this.origin,
    this.foreignNames,
    this.closeEngine,
  );

  final LibraryStore store;
  final StorageOrigin origin;
  final List<ForeignName> foreignNames;
  final Future<Releasing> Function() closeEngine;
}

final class LibraryStoreHeldElsewhere extends LibraryStoreOpened {
  const LibraryStoreHeldElsewhere(super.place, {this.retryingAfter});

  final LibraryStoreStopped? retryingAfter;
}

final class LibraryStoreRefused extends LibraryStoreOpened {
  const LibraryStoreRefused(super.place, this.failure);

  final StorageFailure failure;
}

final class LibraryStoreTooSmall extends LibraryStoreOpened {
  const LibraryStoreTooSmall(super.place, this.maxKeyLength);

  final int maxKeyLength;
}

final class LibraryStoreStopped extends LibraryStoreOpened {
  const LibraryStoreStopped(super.place, this.failure, this.closeEngine);

  final StorageFailure failure;
  final Future<Releasing> Function() closeEngine;
}

final libraryStoreStoppedProvider = Provider<LibraryStoreStopped?>(
  (ref) => switch (ref.watch(libraryStoreProvider)) {
    final LibraryStoreStopped stopped => stopped,
    LibraryStoreOpening(retryingAfter: final LibraryStoreStopped stopped) ||
    LibraryStoreHeldElsewhere(retryingAfter: final stopped?) =>
      stopped,
    _ => null,
  },
);

final libraryStoreRetryingProvider = Provider<bool>(
  (ref) => switch (ref.watch(libraryStoreProvider)) {
    LibraryStoreOpening(retryingAfter: LibraryStoreStopped()) ||
    LibraryStoreHeldElsewhere(retryingAfter: LibraryStoreStopped()) =>
      true,
    _ => false,
  },
);

final appCanRead = CanRead(
  element: (payload) => canReadElementPayload(payload, MapValue.ascent),
  lineupGroup: appReadsLineup,
);

bool appReadsLineup(LineupGroupPayload payload) {
  final id = payload.data['id'];
  if (id is! String) return false;
  try {
    lineUpGraphFromCloudRows([
      CloudLineupRow(publicId: id, payload: payload.toJson()),
    ]);
    return true;
  } on FormatException {
    return false;
  }
}

final libraryStoreProvider =
    NotifierProvider<LibraryStoreNotifier, LibraryStoreState>(
  () => LibraryStoreNotifier(
    reloadOnceWon: kIsWeb ? reloadBrowserPage : null,
  ),
);

class LibraryStoreNotifier extends Notifier<LibraryStoreState> {
  LibraryStoreNotifier({
    this.wrapEngine,
    this.heldRetryAfter = const Duration(seconds: 1),
    this.reloadOnceWon,
  });

  final StorageEngine Function(StorageEngine engine)? wrapEngine;
  final Duration heldRetryAfter;
  final void Function()? reloadOnceWon;
  final _attachAfterReopen = <Future<void> Function(LibraryStore store)>[];

  void attachAfterReopen(Future<void> Function(LibraryStore store) attach) =>
      _attachAfterReopen.add(attach);
  Future<void> _turn = Future<void>.value();
  Future<void>? _closing;
  _OpenAsk? _asked;

  @override
  LibraryStoreState build() => const LibraryStoreOff();

  Future<T> _inTurn<T>(Future<T> Function() task) {
    final run = _turn.then((_) => task());
    _turn = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  Future<LibraryStoreOpened> open(StorePlace place, {String build = ''}) =>
      _open(_OpenAsk(place, build));

  Future<LibraryStoreOpened>? tryAgain() => switch ((_asked, state)) {
        (
          final asked?,
          final LibraryStoreOpened refused &&
              (LibraryStoreRefused() ||
                  LibraryStoreTooSmall() ||
                  LibraryStoreStopped())
        ) =>
          _open(_OpenAsk(asked.place, asked.build), retryingAfter: refused),
        _ => null,
      };

  Future<LibraryStoreOpened> _open(
    _OpenAsk ask, {
    LibraryStoreOpened? retryingAfter,
  }) {
    _closing = null;
    _asked = ask;
    final opening = _inTurn(() async {
      state = LibraryStoreOpening(ask.place, retryingAfter: retryingAfter);
      if (retryingAfter case LibraryStoreStopped(:final closeEngine)) {
        await closeEngine();
      }
      final opened = await _opened(
        ask,
        after: retryingAfter is LibraryStoreStopped ? retryingAfter : null,
      );
      _show(opened);
      return opened;
    });
    unawaited(opening.then((opened) {
      if (opened is LibraryStoreHeldElsewhere) _openWhenLetGo(ask);
    }));
    return opening;
  }

  Future<void> _openWhenLetGo(_OpenAsk ask) async {
    while (identical(_asked, ask) && state is LibraryStoreHeldElsewhere) {
      await Future<void>.delayed(heldRetryAfter);
      await _inTurn(() async {
        if (!identical(_asked, ask)) return;
        if (state case LibraryStoreHeldElsewhere(:final retryingAfter)) {
          final opened = await _opened(ask, after: retryingAfter);
          if ((opened, retryingAfter, reloadOnceWon)
              case (
                LibraryStoreReady(:final store, :final closeEngine),
                null,
                final reload?,
              )) {
            _asked = null;
            await store.close();
            await closeEngine();
            reload();
            return;
          }
          _show(opened);
        }
      });
    }
  }

  Future<LibraryStoreOpened> _opened(
    _OpenAsk ask, {
    required LibraryStoreStopped? after,
  }) async {
    final opened = await openLibraryStore(
      ask.place,
      build: ask.build,
      wrapEngine: wrapEngine,
    );
    if (after == null) return opened;
    Future<Releasing> nothingToClose() async => const Released();
    switch (opened) {
      case LibraryStoreReady(:final place, :final store, :final closeEngine):
        for (final attach in [..._attachAfterReopen]) {
          try {
            await attach(store);
          } on Object catch (error, stackTrace) {
            AppErrorReporter.reportError(
              'The library could not be served from the reopened store, so '
              'saving stays stopped: $error',
              error: error,
              stackTrace: stackTrace,
              source: 'libraryStore.reopen',
              promptUser: false,
            );
            await store.close();
            await closeEngine();
            return LibraryStoreStopped(
              place,
              DeviceFailure('the library could not be served from the '
                  'reopened store: $error'),
              nothingToClose,
            );
          }
        }
        return opened;
      case LibraryStoreRefused(:final place, :final failure):
        return LibraryStoreStopped(place, failure, nothingToClose);
      case LibraryStoreTooSmall(:final place, :final maxKeyLength):
        return LibraryStoreStopped(
          place,
          DeviceFailure(
              'the storage holds keys of only $maxKeyLength characters'),
          nothingToClose,
        );
      case LibraryStoreHeldElsewhere(:final place):
        return LibraryStoreHeldElsewhere(place, retryingAfter: after);
      case LibraryStoreStopped():
        return opened;
    }
  }

  void _show(LibraryStoreOpened opened) {
    state = opened;
    if (opened case LibraryStoreReady(:final store)) {
      store.changes.listen(null, onDone: () => _stopped(opened));
    }
  }

  void _stopped(LibraryStoreReady ready) {
    if (!identical(state, ready) || _closing != null) return;
    if (ready.store.library
        case LibraryShut(failure: final StoreStopped failure)) {
      state = LibraryStoreStopped(ready.place, failure, ready.closeEngine);
    }
  }

  Future<void> close() {
    _asked = null;
    return _closing ??= _inTurn(_close);
  }

  Future<void> _close() async {
    switch (state) {
      case LibraryStoreReady(:final store, :final closeEngine):
        final released = await store.close();
        await closeEngine();
        state = LibraryStoreClosed(released);
      case LibraryStoreStopped(:final closeEngine):
        state = LibraryStoreClosed(await closeEngine());
      case LibraryStoreOff() ||
            LibraryStoreOpening() ||
            LibraryStoreClosed() ||
            LibraryStoreHeldElsewhere() ||
            LibraryStoreRefused() ||
            LibraryStoreTooSmall():
        break;
    }
  }
}

final class _OpenAsk {
  _OpenAsk(this.place, this.build);

  final StorePlace place;
  final String build;
}
