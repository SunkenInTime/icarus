@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/library_store_sqlite.dart';

Future<void> _deleteDatabase(String name) {
  final deleted = Completer<void>();
  final indexedDb = globalContext['indexedDB']! as JSObject;
  final request = indexedDb.callMethod<JSObject>(
    'deleteDatabase'.toJS,
    name.toJS,
  );
  request['onsuccess'] = ((JSAny? _) => deleted.complete()).toJS;
  request['onerror'] =
      ((JSAny? _) => deleted.completeError('$name was not deleted')).toJS;
  return deleted.future;
}

Future<void> _close(LibraryStoreOpened opened) async {
  if (opened case LibraryStoreReady(:final store, :final closeEngine)) {
    await store.close();
    await closeEngine();
  }
}

void main() {
  late String name;
  var count = 0;

  setUp(() async {
    name = 'icarus-library-open-test-${count++}';
    await _deleteDatabase(name);
  });

  tearDown(() => _deleteDatabase(name));

  test(
      'the web build opens the store in a browser database, finds it held '
      'while it is open elsewhere, and opens it again once that closes',
      () async {
    final place = StoreDatabase(name);

    final first = await openLibraryStore(place, build: 'test');
    expect(first, isA<LibraryStoreReady>());
    expect(first.place, place);

    final second = await openLibraryStore(place, build: 'test');
    expect(second, isA<LibraryStoreHeldElsewhere>(),
        reason: 'a second tab cannot take the store while the first holds it');

    await _close(first);
    final again = await openLibraryStore(place, build: 'test');
    expect(again, isA<LibraryStoreReady>(),
        reason: 'the store opens again once the tab holding it lets go');
    await _close(again);
  });
}
