import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:icarus_library/engine_contract.dart';
import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/indexed_db_storage.dart';
import 'package:icarus_library/src/indexed_db/indexed_db_engine.dart'
    show IndexedDbEngineHold;
import 'package:web/web.dart';

import '../crash_harness.dart';
import '../store_support.dart';

const _patch = '''
(() => {
  if (globalThis.icarusFaults) return;
  const switchedOff = () => ({
    abortNext: false,
    quotaNext: false,
    throwValue: null,
    rejectLocks: false,
    dropOptions: false,
    plainThrowValue: null,
    abortThrows: false,
    openThrows: false,
    storeNamesThrow: false,
    hideDurability: false,
    cursorKeyThrows: false,
    room: null,
    written: 0,
    estimateFails: null,
    closeThrows: false,
    deleteThrows: false,
    errorThrows: false,
    swallowComplete: false,
    swallowReads: false,
    storeCreationThrows: false,
    deleteOnVersionError: false,
    cut: null,
    writes: 0,
    full: false,
    slowUpgradeUntil: 0,
    swallowRowReads: false,
    readDelay: 0,
  });
  const faults = { ...switchedOff(), estimates: 0, opened: [] };
  globalThis.icarusFaults = faults;
  const request = LockManager.prototype.request;
  LockManager.prototype.request = function (...args) {
    if (faults.rejectLocks) {
      return Promise.reject(new DOMException('locks are denied', 'SecurityError'));
    }
    return request.apply(this, args);
  };
  const transaction = IDBDatabase.prototype.transaction;
  const unpatchedTransaction = transaction;
  IDBDatabase.prototype.transaction = function (...args) {
    const cut = faults.cut;
    let number = 0;
    if (args[1] === 'readwrite') {
      faults.writes++;
      number = faults.writes;
    }
    const hit = cut && (cut.onward ? number >= cut.write : cut.write === number);
    if (hit && !cut.onward) faults.cut = null;
    if (hit && cut.kind === 'start') {
      throw new TypeError('the transaction could not start');
    }
    const made = transaction.apply(this, faults.dropOptions ? args.slice(0, 2) : args);
    if (faults.swallowComplete && args[1] === 'readwrite') {
      Object.defineProperty(made, 'oncomplete', { set() {}, get() { return null; } });
    }
    if (hit && cut.kind === 'silence') {
      Object.defineProperty(made, 'oncomplete', { set() {}, get() { return null; } });
    }
    if (hit && (cut.kind === 'quota' || cut.kind === 'abort')) {
      made.icarusCut = cut;
      made.icarusOps = [];
    }
    if (faults.full && args[1] === 'readwrite') {
      made.icarusCut = { kind: 'quota', keep: 'none' };
      made.icarusOps = [];
    }
    return made;
  };
  const setSuccess = Object.getOwnPropertyDescriptor(IDBRequest.prototype, 'onsuccess').set;
  const answerLate = (request) => {
    const wait = faults.readDelay;
    if (!(wait > 0)) return;
    Object.defineProperty(request, 'onsuccess', {
      configurable: true,
      set(handle) { setSuccess.call(this, handle && ((event) => setTimeout(() => handle(event), wait))); },
      get() { return null; },
    });
  };
  const getAll = IDBObjectStore.prototype.getAll;
  IDBObjectStore.prototype.getAll = function (...args) {
    const request = getAll.apply(this, args);
    if (faults.swallowReads || (faults.swallowRowReads && this.name === 'rows')) {
      Object.defineProperty(request, 'onsuccess', { set() {}, get() { return null; } });
    } else {
      answerLate(request);
    }
    return request;
  };
  const getAllKeys = IDBObjectStore.prototype.getAllKeys;
  IDBObjectStore.prototype.getAllKeys = function (...args) {
    const request = getAllKeys.apply(this, args);
    answerLate(request);
    return request;
  };
  const createObjectStore = IDBDatabase.prototype.createObjectStore;
  IDBDatabase.prototype.createObjectStore = function (...args) {
    if (faults.storeCreationThrows) throw new TypeError('the store cannot be made');
    const made = createObjectStore.apply(this, args);
    if (args[0] === 'last' && Date.now() < faults.slowUpgradeUntil) {
      const until = faults.slowUpgradeUntil;
      const spin = () => {
        if (Date.now() >= until) return;
        made.get('spin').onsuccess = spin;
      };
      spin();
    }
    return made;
  };
  const abort = IDBTransaction.prototype.abort;
  IDBTransaction.prototype.abort = function (...args) {
    if (faults.abortThrows) throw new TypeError('abort is broken');
    return abort.apply(this, args);
  };
  const durability = Object.getOwnPropertyDescriptor(IDBTransaction.prototype, 'durability');
  Object.defineProperty(IDBTransaction.prototype, 'durability', {
    configurable: true,
    get() { return faults.hideDurability ? undefined : durability.get.call(this); },
  });
  const storeNames = Object.getOwnPropertyDescriptor(IDBDatabase.prototype, 'objectStoreNames');
  Object.defineProperty(IDBDatabase.prototype, 'objectStoreNames', {
    configurable: true,
    get() {
      if (faults.storeNamesThrow) throw new TypeError('store names are broken');
      return storeNames.get.call(this);
    },
  });
  const cursorKey = Object.getOwnPropertyDescriptor(IDBCursor.prototype, 'key');
  Object.defineProperty(IDBCursor.prototype, 'key', {
    configurable: true,
    get() {
      if (faults.cursorKeyThrows) throw new TypeError('cursor keys are broken');
      return cursorKey.get.call(this);
    },
  });
  const estimate = StorageManager.prototype.estimate;
  StorageManager.prototype.estimate = function (...args) {
    faults.estimates++;
    if (faults.estimateFails === 'reject') return Promise.reject(new DOMException('no estimate', 'UnknownError'));
    if (faults.estimateFails === 'throw') throw new TypeError('estimate is broken');
    if (faults.estimateFails === 'hang') return new Promise(() => {});
    if (faults.estimateFails === 'badShape') {
      return Promise.resolve({ get quota() { throw new TypeError('no quota'); }, usage: 0 });
    }
    if (faults.room === null) return estimate.apply(this, args);
    return Promise.resolve({ quota: faults.room + 4096, usage: 4096 + faults.written });
  };
  const close = IDBDatabase.prototype.close;
  IDBDatabase.prototype.close = function (...args) {
    if (faults.closeThrows) throw new TypeError('close is broken');
    return close.apply(this, args);
  };
  const deleteDatabase = IDBFactory.prototype.deleteDatabase;
  IDBFactory.prototype.deleteDatabase = function (...args) {
    if (faults.deleteThrows) throw new TypeError('delete is broken');
    return deleteDatabase.apply(this, args);
  };
  const transactionError = Object.getOwnPropertyDescriptor(IDBTransaction.prototype, 'error');
  Object.defineProperty(IDBTransaction.prototype, 'error', {
    configurable: true,
    get() {
      if (faults.errorThrows) throw new TypeError('the error is broken');
      return transactionError.get.call(this);
    },
  });
  faults.putRecord = (name, text) => new Promise((resolve) => {
    const opening = indexedDB.open(name);
    opening.onsuccess = () => {
      const db = opening.result;
      const transaction = db.transaction('last', 'readwrite');
      transaction.objectStore('last').put(text, 'commit');
      transaction.oncomplete = () => { db.close(); resolve(); };
    };
  });
  faults.makeFormatOne = (name, area, key, value) => new Promise((resolve) => {
    const opening = indexedDB.open(name, 1);
    opening.onupgradeneeded = () => opening.result.createObjectStore('rows');
    opening.onsuccess = () => {
      const db = opening.result;
      const transaction = db.transaction('rows', 'readwrite');
      transaction.objectStore('rows').put(value, [area, key]);
      transaction.oncomplete = () => { db.close(); resolve(); };
    };
  });
  faults.putRaw = (name, area, key, kind) => new Promise((resolve) => {
    const opening = indexedDB.open(name);
    opening.onsuccess = () => {
      const db = opening.result;
      const transaction = db.transaction('rows', 'readwrite');
      const value = kind.startsWith('text:') ? kind.slice(5) : { null: null, undefined: undefined, number: 5 }[kind];
      transaction.objectStore('rows').put(value, [area, key]);
      transaction.oncomplete = () => { db.close(); resolve(); };
    };
  });
  const locks = Object.getOwnPropertyDescriptor(Navigator.prototype, 'locks');
  faults.hideLocks = (hidden) => {
    if (hidden) delete Navigator.prototype.locks;
    else Object.defineProperty(Navigator.prototype, 'locks', locks);
  };
  faults.switchAllOff = () => {
    Object.assign(faults, switchedOff());
    faults.hideLocks(false);
  };
  const open = IDBFactory.prototype.open;
  IDBFactory.prototype.open = function (...args) {
    if (faults.openThrows) throw new TypeError('open is broken');
    const opening = open.apply(this, args);
    if (faults.deleteOnVersionError && args.length > 1) {
      opening.addEventListener('error', () => {
        if (opening.error && opening.error.name === 'VersionError') {
          faults.deleteOnVersionError = false;
          deleteDatabase.call(indexedDB, args[0]);
        }
      });
    }
    opening.addEventListener('success', () => faults.opened.push(opening.result));
    return opening;
  };
  const originals = {};
  const wrap = (name) => {
    const original = IDBObjectStore.prototype[name];
    originals[name] = original;
    IDBObjectStore.prototype[name] = function (...args) {
      if (name === 'put' && faults.throwValue !== null && args[0] === faults.throwValue) {
        throw new DOMException('the value cannot be cloned', 'DataCloneError');
      }
      if (name === 'put' && faults.plainThrowValue !== null && args[0] === faults.plainThrowValue) {
        throw new TypeError('the value is broken');
      }
      const request = original.apply(this, args);
      if (name === 'put' && typeof args[0] === 'string') {
        request.addEventListener('success', () => { faults.written += args[0].length; });
      }
      const cutting = this.transaction.icarusCut;
      if (cutting) {
        const transaction = this.transaction;
        const ops = transaction.icarusOps;
        ops.push({ store: this.name, name, args });
        if (ops.length === 1) {
          request.addEventListener('success', () => {
            if (cutting.kind === 'quota') {
              Object.defineProperty(transaction, 'error', {
                value: new DOMException('the quota was exceeded', 'QuotaExceededError'),
              });
            }
            transaction.abort();
            const kept = { none: [], first: ops.slice(0, 1), last: ops.slice(-1) }[cutting.keep];
            if (kept.length > 0) {
              const leak = unpatchedTransaction.call(transaction.db, [...new Set(kept.map((op) => op.store))], 'readwrite');
              for (const op of kept) originals[op.name].apply(leak.objectStore(op.store), op.args);
            }
          });
        }
      }
      if (faults.abortNext || faults.quotaNext) {
        if (cutting) return request;
        const quota = faults.quotaNext;
        faults.abortNext = false;
        faults.quotaNext = false;
        const transaction = this.transaction;
        request.addEventListener('success', () => {
          if (quota) {
            Object.defineProperty(transaction, 'error', {
              value: new DOMException('the quota was exceeded', 'QuotaExceededError'),
            });
          }
          transaction.abort();
        });
      }
      return request;
    };
  };
  wrap('put');
  wrap('delete');
})();
''';

JSObject get _faults {
  globalContext.callMethod('eval'.toJS, _patch.toJS);
  return globalContext['icarusFaults']! as JSObject;
}

void switchEveryFaultOff() => _faults.callMethod<JSAny?>('switchAllOff'.toJS);

void abortNextAfterItsFirstRequest() => _faults['abortNext'] = true.toJS;

void exceedQuotaNext() => _faults['quotaNext'] = true.toJS;

void throwOnPutOf(String? value) => _faults['throwValue'] = value?.toJS;

void throwPlainlyOnPutOf(String? value) =>
    _faults['plainThrowValue'] = value?.toJS;

void abortThrows(bool throws) => _faults['abortThrows'] = throws.toJS;

void openThrows(bool throws) => _faults['openThrows'] = throws.toJS;

void storeNamesThrow(bool throws) => _faults['storeNamesThrow'] = throws.toJS;

void hideDurability(bool hide) => _faults['hideDurability'] = hide.toJS;

void cursorKeysThrow(bool throws) => _faults['cursorKeyThrows'] = throws.toJS;

void pretendRoomLeft(int? bytes) {
  _faults['room'] = bytes?.toJS;
  _faults['written'] = 0.toJS;
}

int get estimatesAsked => (_faults['estimates']! as JSNumber).toDartInt;

Future<bool> databaseExists(String name) async {
  final listed = await window.indexedDB.databases().toDart;
  return listed.toDart.any((info) => info.name == name);
}

Future<bool> lockIsFree(String name) async {
  final state = await window.navigator.locks.query().toDart;
  return !state.held.toDart.any((lock) => lock.name == name);
}

Future<void> putRaw(String name, String area, String key, String kind) =>
    (_faults.callMethod<JSPromise<JSAny?>>(
      'putRaw'.toJS,
      name.toJS,
      area.toJS,
      key.toJS,
      kind.toJS,
    )).toDart;

void estimateFails(String? how) => _faults['estimateFails'] = how?.toJS;

void hideWebLocks(bool hidden) =>
    _faults.callMethod<JSAny?>('hideLocks'.toJS, hidden.toJS);

void swallowCompletions(bool swallow) =>
    _faults['swallowComplete'] = swallow.toJS;

void swallowReads(bool swallow) => _faults['swallowReads'] = swallow.toJS;

void answerReadsLate(Duration by) =>
    _faults['readDelay'] = by.inMilliseconds.toJS;

void storeCreationThrows(bool throws) =>
    _faults['storeCreationThrows'] = throws.toJS;

void deleteOnVersionError(bool delete) =>
    _faults['deleteOnVersionError'] = delete.toJS;

void cutWrite(
  String kind,
  int write, {
  String keep = 'none',
  bool onward = false,
}) {
  final cut = JSObject()
    ..['kind'] = kind.toJS
    ..['write'] = write.toJS
    ..['keep'] = keep.toJS
    ..['onward'] = onward.toJS;
  _faults['writes'] = 0.toJS;
  _faults['cut'] = cut;
}

void clearCut() => _faults['cut'] = null;

void slowUpgradeFor(Duration delay) => _faults['slowUpgradeUntil'] =
    (DateTime.now().millisecondsSinceEpoch + delay.inMilliseconds).toJS;

void swallowRowReads(bool swallow) => _faults['swallowRowReads'] = swallow.toJS;

Future<int?> versionOf(String name) async {
  final listed = await window.indexedDB.databases().toDart;
  for (final info in listed.toDart) {
    if (info.name == name) return info.version;
  }
  return null;
}

void storageFull(bool full) => _faults['full'] = full.toJS;

Future<void> putRecord(String name, String text) =>
    (_faults.callMethod<JSPromise<JSAny?>>(
      'putRecord'.toJS,
      name.toJS,
      text.toJS,
    )).toDart;

Future<void> makeFormatOne(
  String name,
  String area,
  String key,
  String value,
) => (_faults.callMethod<JSPromise<JSAny?>>(
  'makeFormatOne'.toJS,
  name.toJS,
  area.toJS,
  key.toJS,
  value.toJS,
)).toDart;

void closeThrows(bool throws) => _faults['closeThrows'] = throws.toJS;

void deleteThrows(bool throws) => _faults['deleteThrows'] = throws.toJS;

void transactionErrorThrows(bool throws) =>
    _faults['errorThrows'] = throws.toJS;

Future<IDBDatabase> openRaw(String name) {
  final opened = Completer<IDBDatabase>();
  final opening = window.indexedDB.open(name);
  opening.onsuccess = ((Event _) => opened.complete(
    opening.result! as IDBDatabase,
  )).toJS;
  return opened.future;
}

void rejectLockRequests(bool reject) => _faults['rejectLocks'] = reject.toJS;

void dropTransactionOptions(bool drop) => _faults['dropOptions'] = drop.toJS;

void forceCloseOpenedDatabases() {
  for (final db in (_faults['opened']! as JSArray<IDBDatabase>).toDart) {
    db.dispatchEvent(Event('close'));
  }
  _faults['opened'] = JSArray<IDBDatabase>();
}

Future<bool> upgradeFinishes(String name, int version) {
  final finished = Completer<bool>();
  final opening = window.indexedDB.open(name, version);
  opening
    ..onsuccess = ((Event _) {
      (opening.result! as IDBDatabase).close();
      finished.complete(true);
    }).toJS
    ..onerror = ((Event _) => finished.complete(false)).toJS;
  return finished.future.timeout(
    const Duration(seconds: 5),
    onTimeout: () => false,
  );
}

Future<void> deleteDatabase(String name) {
  final deleted = Completer<void>();
  final request = window.indexedDB.deleteDatabase(name);
  request
    ..onsuccess = ((Event _) => deleted.complete()).toJS
    ..onerror = ((Event _) => deleted.completeError('not deleted')).toJS;
  return deleted.future;
}

Future<IndexedDbLease> openIndexedDb(String name) async =>
    switch (await IndexedDbEngine(name).lease()) {
      Leased(:final lease) => lease as IndexedDbLease,
      final other => throw StateError('$other'),
    };

const _secondContext = '''
onmessage = async ({ data: { name, area } }) => {
  let refusals = 0;
  for (;;) {
    const read = await navigator.locks.request(name, { ifAvailable: true }, async (lock) => {
      if (!lock) return null;
      const db = await new Promise((resolve, reject) => {
        const opening = indexedDB.open(name);
        opening.onsuccess = () => resolve(opening.result);
        opening.onerror = () => reject(opening.error);
      });
      const rows = db.transaction('rows', 'readonly').objectStore('rows');
      const values = await new Promise((resolve) => {
        const request = rows.getAll(IDBKeyRange.bound([area, ''], [area, []], false, true));
        request.onsuccess = () => resolve(request.result);
      });
      db.close();
      return values;
    });
    if (read) {
      postMessage({ refusals, values: read });
      return;
    }
    refusals++;
    await new Promise((resolve) => setTimeout(resolve, 0));
  }
};
''';

Future<(int, List<String>)> readFromAnotherContext(String name, String area) {
  final worker = Worker(
    URL
        .createObjectURL(
          Blob(
            [_secondContext.toJS].toJS,
            BlobPropertyBag(type: 'text/javascript'),
          ),
        )
        .toJS,
  );
  final read = Completer<(int, List<String>)>();
  worker
    ..onmessage = ((MessageEvent event) {
      final data = event.data! as JSObject;
      read.complete((
        (data['refusals']! as JSNumber).toDartInt,
        [
          for (final value in (data['values']! as JSArray<JSString>).toDart)
            value.toDart,
        ],
      ));
      worker.terminate();
    }).toJS
    ..postMessage({'name': name, 'area': area}.jsify());
  return read.future;
}

var _databases = 0;

final class IndexedDbCrashHarness implements CrashHarness {
  late String _name;
  final _engines = <IndexedDbEngine>[];
  int _steps = 0;
  int? _crashAt;
  int _armedFrom = 0;
  bool _crashed = false;

  @override
  String get name =>
      'IndexedDB in this browser, aborting a transaction after its first '
      'request succeeded and stopping there';

  @override
  Future<void> start(Contents seed) async {
    await _closeOpen();
    _name = 'icarus-crash-${_databases++}';
    await deleteDatabase(_name);
    final lease = await openIndexedDb(_name);
    for (final MapEntry(key: area, value: values) in seed.entries) {
      if (await put(lease, area, values)
          case CommitRefused(:final failure) || CommitUnknown(:final failure)) {
        throw StateError('seed not written: $failure');
      }
    }
    await lease.release();
    _crashed = false;
    _crashAt = null;
  }

  Future<void> _closeOpen() async {
    for (final engine in _engines) {
      await engine.close();
    }
    _engines.clear();
  }

  @override
  Future<StorageEngine> open() async {
    final engine = IndexedDbEngine(_name);
    _engines.add(engine);
    return WrappingEngine(engine, (lease) => _AbortingLease(this, lease));
  }

  bool _step() {
    if (_crashed) return false;
    _steps++;
    if (_crashAt case final at? when _steps >= at) {
      _crashed = true;
      abortNextAfterItsFirstRequest();
    }
    return true;
  }

  @override
  void arm(int step) {
    _armedFrom = _steps;
    _crashAt = _steps + step;
  }

  @override
  void disarm() {
    _armedFrom = _steps;
    _crashAt = null;
  }

  @override
  int get stepsSinceArmed => _steps - _armedFrom;

  @override
  bool get crashed => _crashed;

  @override
  Future<void> crash() async {
    _crashed = true;
    await _closeOpen();
    _crashed = false;
    _crashAt = null;
  }

  @override
  Future<void> finish() async {
    await _closeOpen();
    await deleteDatabase(_name);
  }
}

final class _AbortingLease extends ForwardingLease {
  _AbortingLease(this._harness, super.inner);

  final IndexedDbCrashHarness _harness;

  static const _stopped = StorageFailed<Never>(
    DeviceFailure('the tab stopped'),
  );

  @override
  Future<KeyRead> read(String area, String key) async => _harness._crashed
      ? const KeyNotRead(DeviceFailure('the tab stopped'))
      : await inner.read(area, key);

  @override
  Future<Stored<List<String>>> keys(String area, String prefix) async =>
      _harness._crashed ? _stopped : await inner.keys(area, prefix);

  @override
  Future<Committing> commit(List<Change> changes) async {
    if (_harness._crashed) {
      return const CommitRefused(DeviceFailure('the tab stopped'));
    }
    final crashing = !_harness._step() || _harness._crashed;
    final result = await inner.commit(changes);
    return switch (result) {
      CommitApplied() when crashing => throw StateError(
        'the transaction was not aborted',
      ),
      _ => result,
    };
  }
}

final class IndexedDbContractHarness implements EngineHarness {
  IndexedDbContractHarness(this.name);

  final String name;

  @override
  Future<StorageEngine> open() async => IndexedDbEngine(name);

  @override
  Future<void> close(StorageEngine engine) =>
      (engine as IndexedDbEngine).close();

  @override
  Future<void> crash(StorageEngine engine) =>
      (engine as IndexedDbEngine).close();

  @override
  PendingWrite holdNextWrite(StorageEngine engine) =>
      (engine as IndexedDbEngine).holdNextCommit();
}

Future<void> _writeBehindTheLease(String name, List<Change> changes) {
  final written = Completer<void>();
  final opening = window.indexedDB.open(name);
  opening.onsuccess = ((Event _) {
    final db = opening.result! as IDBDatabase;
    final transaction = db.transaction('rows'.toJS, 'readwrite');
    final rows = transaction.objectStore('rows');
    for (final change in changes) {
      if (change case Put(:final area, :final key, :final value)) {
        rows.put(value.toJS, [area.toJS, key.toJS].toJS);
      }
    }
    transaction.oncomplete = ((Event _) {
      db.close();
      written.complete();
    }).toJS;
  }).toJS;
  return written.future;
}

final class _StaleWriterLease extends ForwardingLease {
  _StaleWriterLease(this._engine, super.inner);

  final StaleWriterEngine _engine;

  @override
  Future<Committing> commit(List<Change> changes) async {
    if (_engine._hold case final hold?) {
      _engine._hold = null;
      hold._reached.complete();
      await hold._letGo.future;
      await _writeBehindTheLease(_engine.inner.name, changes);
      return const CommitApplied();
    }
    return inner.commit(changes);
  }
}

final class StaleWriterEngine implements StorageEngine {
  StaleWriterEngine(this.inner);

  final IndexedDbEngine inner;
  _HeldCommit? _hold;

  @override
  Future<Leasing> lease() async => switch (await inner.lease()) {
    Leased(:final lease) => Leased(_StaleWriterLease(this, lease)),
    final other => other,
  };
}

final class StaleWriterHarness extends IndexedDbContractHarness {
  StaleWriterHarness(super.name);

  @override
  Future<StorageEngine> open() async =>
      StaleWriterEngine(IndexedDbEngine(name));

  @override
  Future<void> close(StorageEngine engine) =>
      (engine as StaleWriterEngine).inner.close();

  @override
  Future<void> crash(StorageEngine engine) =>
      (engine as StaleWriterEngine).inner.close();

  @override
  PendingWrite holdNextWrite(StorageEngine engine) =>
      (engine as StaleWriterEngine)._hold = _HeldCommit();
}

final class _HeldCommit implements PendingWrite {
  final _reached = Completer<void>();
  final _letGo = Completer<void>();

  @override
  Future<void> get reached => _reached.future;

  @override
  void letGo() => _letGo.complete();
}
