import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/library_rows/page_items.dart';
import 'package:icarus/library_store/library_store_sqlite.dart';
import 'package:icarus_library/icarus_library.dart';
import 'package:path/path.dart' as path;

File libraryStoreFile(String hiveDirectory) =>
    File(path.join(hiveDirectory, 'library_store', 'library.sqlite'));

const webLibraryStoreName = 'icarus-library';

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
  const LibraryStoreHeldElsewhere(super.place);
}

final class LibraryStoreRefused extends LibraryStoreOpened {
  const LibraryStoreRefused(super.place, this.failure);

  final StorageFailure failure;
}

final class LibraryStoreTooSmall extends LibraryStoreOpened {
  const LibraryStoreTooSmall(super.place, this.maxKeyLength);

  final int maxKeyLength;
}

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
  LibraryStoreNotifier.new,
);

class LibraryStoreNotifier extends Notifier<LibraryStoreState> {
  LibraryStoreNotifier({
    this.wrapEngine,
    this.heldRetryAfter = const Duration(seconds: 1),
  });

  final StorageEngine Function(StorageEngine engine)? wrapEngine;
  final Duration heldRetryAfter;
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
              (LibraryStoreRefused() || LibraryStoreTooSmall())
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
      final opened = await openLibraryStore(
        ask.place,
        build: ask.build,
        wrapEngine: wrapEngine,
      );
      state = opened;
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
        if (!identical(_asked, ask) || state is! LibraryStoreHeldElsewhere) {
          return;
        }
        state = await openLibraryStore(
          ask.place,
          build: ask.build,
          wrapEngine: wrapEngine,
        );
      });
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
