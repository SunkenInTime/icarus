import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:convex_flutter/convex_flutter.dart' as native;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/cloud_library_models.dart';
import 'package:icarus/collab/cloud_library_copy.dart';
import 'package:icarus/collab/cloud_strategy_copy_box.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/copied_version.dart';
import 'package:icarus/collab/generated/generated.dart';
import 'package:icarus/collab/transport/convex_transport.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/domain/folder.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/cloud_copy_scope_provider.dart';
import 'package:icarus/providers/collab/cloud_media_cache_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_copy_provider.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../collab/strategy_copy_fixtures.dart';

const _deployment = 'https://one.convex.cloud';

/// The scope of [accountId] signing in now: a session of its own.
CloudCopyScope _beginSession(String accountId) =>
    CloudCopyScope.begin(deploymentUrl: _deployment, accountId: accountId);

late CloudCopyScope _scope;

final _connected = StateProvider<bool>((ref) => true);

void main() {
  late _Repository repository;
  late MemoryCloudStrategyCopyStore store;
  late _RecordingMediaCache media;
  String? openInEditor;

  ProviderContainer start() {
    final container = ProviderContainer(overrides: [
      convexStrategyRepositoryProvider.overrideWithValue(repository),
      authProvider.overrideWith(_ReadyAuthProvider.new),
      cloudOfflineProvider.overrideWithValue(false),
      convexConnectionSnapshotProvider
          .overrideWith((ref) => ref.watch(_connected)),
      cloudStrategyCopyStoreProvider.overrideWithValue(store),
      cloudCopyScopeProvider.overrideWith((ref) {
        final accountId = ref.watch(authProvider.select((a) => a.user?.id));
        return accountId == null ? null : _beginSession(accountId);
      }),
      cloudMediaCacheProvider.overrideWith(() => media),
      remoteEditorSnapshotProvider.overrideWith(() => _Editor(openInEditor)),
    ]);
    addTearDown(container.dispose);
    container.read(strategyCopyRefresherProvider);
    return container;
  }

  setUp(() {
    _scope = _beginSession('account-a');
    repository = _Repository();
    store = MemoryCloudStrategyCopyStore();
    media = _RecordingMediaCache();
    openInEditor = 'opened';
  });

  _testOnFakeClock(
      'once the cloud is ready, every strategy in the library and Shared is '
      'kept with its images', () async {
    repository.owned = {'mine'};
    repository.sharedDirectly = {'shared'};
    repository.inSharedFolders = {'in-folder'};
    start();
    await _settle();

    expect(repository.fullReads, ['mine', 'shared', 'in-folder']);
    for (final id in ['mine', 'shared', 'in-folder']) {
      expect(store.keepsStrategy(_scope, id), isTrue, reason: id);
      expect(store.lastFullRefresh(_scope, id), isNotNull);
    }
    expect(
      media.cached['mine'],
      unorderedEquals(['picture', 'lineup-image']),
    );
  });

  _testOnFakeClock('a fresh copy is left alone; one a day old is read again', () async {
    repository.owned = {'fresh', 'old'};
    final now = DateTime.now();
    for (final (id, age) in [
      ('fresh', const Duration(hours: 1)),
      ('old', const Duration(hours: 25)),
    ]) {
      await store.writeFullSnapshot(
        _scope,
        repository.answerFor(id),
        askedAt: now.subtract(age),
        arrivedAt: now.subtract(age),
      );
      await store.noteFullRefresh(_scope, id, at: now.subtract(age));
    }
    start();
    await _settle();
    expect(repository.fullReads, ['old']);
  });

  _testOnFakeClock('a strategy no longer in any list is dropped from the copy', () async {
    await store.writeFullSnapshot(
      _scope,
      repository.answerFor('gone'),
      askedAt: DateTime.now(),
      arrivedAt: DateTime.now(),
    );
    repository.owned = {'mine'};
    start();
    await _settle();
    expect(store.keptStrategyIds(_scope), {'mine'});
  });

  _testOnFakeClock(
      'a read that times out, while the cloud stays connected, does not stop '
      'the strategies after it from being kept offline', () async {
    repository.owned = {'one', 'two', 'three'};
    repository.failingReads['two'] = TimeoutException('no answer');
    start();
    await _settle();
    expect(repository.fullReads, ['one', 'two', 'three']);
    expect(store.keptStrategyIds(_scope), {'one', 'three'});
  });

  _testOnFakeClock('three reads in a row that time out, still connected, stop the walk',
      () async {
    repository.owned = {'one', 'two', 'three', 'four', 'five'};
    repository.unanswered = true;
    start();
    await _settle();
    expect(repository.fullReads, ['one', 'two', 'three']);
  });

  _testOnFakeClock(
      'a read the server fails, while the cloud is connected, does not stop '
      'the strategies after it from being kept offline', () async {
    repository.owned = {'one', 'two', 'three'};
    repository.failingReads['two'] = const native.ClientError.serverError(
      msg: 'Function execution timed out (maximum duration: 1s)',
    );
    start();
    await _settle();
    await _settle();
    expect(repository.fullReads, ['one', 'two', 'three']);
    expect(store.keptStrategyIds(_scope), {'one', 'three'});
  });

  _testOnFakeClock(
      'two reads in a row that the server fails do not stop the strategy '
      'after them from being kept offline', () async {
    repository.owned = {'one', 'two', 'three', 'four'};
    for (final id in ['two', 'three']) {
      repository.failingReads[id] = const native.ClientError.serverError(
        msg: 'Function execution timed out (maximum duration: 1s)',
      );
    }
    start();
    await _settle();
    await _settle();
    expect(repository.fullReads, ['one', 'two', 'three', 'four']);
    expect(store.keptStrategyIds(_scope), {'one', 'four'});
  });

  group('an old copy', () {
    /// Keeps [id] in the copy as read [age] ago, with the version the read
    /// was of unless [versioned] is false (copies kept before versions were).
    Future<void> keepOld(
      String id, {
      Duration age = const Duration(hours: 25),
      bool versioned = true,
    }) async {
      final at = DateTime.now().subtract(age);
      final answer = repository.answerFor(id);
      await store.writeFullSnapshot(_scope, answer, askedAt: at, arrivedAt: at);
      await store.noteFullRefresh(_scope, id,
          at: at, version: versioned ? copiedVersionOf(answer) : null);
    }

    _testOnFakeClock('the server still holds as it was is kept without reading it',
        () async {
      repository.owned = {'one'};
      await keepOld('one');
      start();
      await _settle();
      expect(repository.versionChecks, [
        ['one'],
      ]);
      expect(repository.fullReads, isEmpty);
      expect(
        DateTime.now().difference(store.lastFoundCurrent(_scope, 'one')!),
        lessThan(const Duration(minutes: 1)),
      );
      // The last full read is still when it was.
      expect(
        DateTime.now().difference(store.lastFullRefresh(_scope, 'one')!),
        greaterThan(const Duration(hours: 24)),
      );
    });

    _testOnFakeClock('found current within a day is not asked about again', () async {
      repository.owned = {'one'};
      await keepOld('one');
      await store.noteFoundCurrent(
        _scope,
        'one',
        at: DateTime.now().subtract(const Duration(hours: 1)),
      );
      start();
      await _settle();
      expect(repository.versionChecks, isEmpty);
      expect(repository.fullReads, isEmpty);
    });

    _testOnFakeClock('read whole more than a week ago is read again, changed or not',
        () async {
      repository.owned = {'one'};
      await keepOld('one', age: const Duration(days: 8));
      await store.noteFoundCurrent(
        _scope,
        'one',
        at: DateTime.now().subtract(const Duration(hours: 1)),
      );
      start();
      await _settle();
      expect(repository.versionChecks, isEmpty);
      expect(repository.fullReads, ['one']);
    });

    _testOnFakeClock('a batch the server could not answer reads only its own', () async {
      final ids = [for (var i = 0; i < 150; i++) 's$i'];
      repository.owned = ids.toSet();
      for (final id in ids) {
        await keepOld(id);
      }
      repository.failingVersionChecks = 1;
      start();
      await _settle();
      expect(repository.versionChecks.map((ids) => ids.length), [100, 50]);
      // The second batch was answered: found current, not read again.
      expect(
        [for (final id in ids) store.lastFoundCurrent(_scope, id) != null],
        [for (var i = 0; i < 150; i++) i >= 100],
      );
      expect(repository.fullReads.toSet().intersection(ids.skip(100).toSet()),
          isEmpty);
    });

    _testOnFakeClock('a sign-out while asking writes and drops nothing', () async {
      repository.owned = {'one'};
      repository.gone.add('one');
      await keepOld('one');
      final gate = Completer<void>();
      repository.versionsGate = gate;
      final container = start();
      await _settle(pause: false);
      expect(repository.versionChecks, hasLength(1));

      (container.read(authProvider.notifier) as _ReadyAuthProvider)
          .startSigningOut();
      _beginSession('account-a').endSessions();
      final kept = store.entryKeys.toSet();
      gate.complete();
      await _settle();

      expect(store.entryKeys.toSet(), kept);
      expect(repository.fullReads, isEmpty);
    });

    _testOnFakeClock('whose content moved on is read again', () async {
      repository.owned = {'one'};
      await keepOld('one');
      repository.versions['one'] = 3;
      start();
      await _settle();
      expect(repository.fullReads, ['one']);
      expect(store.copiedVersion(_scope, 'one')?.contentVersion, 3);
    });

    _testOnFakeClock('whose header changed, as a role does, is read again', () async {
      repository.owned = {'one'};
      await keepOld('one');
      repository.roles['one'] = 'editor';
      start();
      await _settle();
      expect(repository.fullReads, ['one']);
    });

    _testOnFakeClock('the server says is gone is dropped unread', () async {
      repository.owned = {'one'};
      await keepOld('one');
      repository.gone.add('one');
      start();
      await _settle();
      expect(repository.fullReads, isEmpty);
      expect(store.keptStrategyIds(_scope), isEmpty);
    });

    _testOnFakeClock('is read whole when the server cannot say', () async {
      repository.owned = {'one', 'two'};
      await keepOld('one');
      await keepOld('two');
      repository.versionsError = TimeoutException('no answer');
      start();
      await _settle();
      expect(repository.fullReads, unorderedEquals(['one', 'two']));
    });

    _testOnFakeClock('kept before versions were is read whole, once', () async {
      repository.owned = {'one'};
      await keepOld('one', versioned: false);
      start();
      await _settle();
      expect(repository.versionChecks, isEmpty);
      expect(repository.fullReads, ['one']);
      expect(store.copiedVersion(_scope, 'one'), isNotNull);
    });

    _testOnFakeClock('copied by a build that keeps fewer fields is read whole, once',
        () async {
      repository.owned = {'one'};
      await keepOld('one', age: const Duration(hours: 1));
      await store.writeEntry(
        store.entryKeys.singleWhere((key) => key.endsWith('refresh')),
        jsonEncode({
          'copyVersion': cloudStrategyCopyVersion,
          'fullRefreshAt': DateTime.now()
              .subtract(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'header': 'header',
          'contentVersion': 1,
        }),
      );
      expect(store.copiedVersion(_scope, 'one'), isNull);

      final container = start();
      await _settle();

      expect(repository.fullReads, ['one']);
      expect(store.missesLaterFields(_scope, 'one'), isFalse);
      expect(store.copiedVersion(_scope, 'one'), isNotNull);

      await container
          .read(strategyCopyRefresherProvider.notifier)
          .refreshLibrary();
      await _settle();

      expect(repository.fullReads, ['one']);
    });

    _testOnFakeClock('a fresh one is not asked about', () async {
      repository.owned = {'one'};
      await keepOld('one', age: const Duration(hours: 1));
      start();
      await _settle();
      expect(repository.versionChecks, isEmpty);
      expect(repository.fullReads, isEmpty);
    });

    _testOnFakeClock('a large library is asked about 100 at a time', () async {
      final ids = [for (var i = 0; i < 150; i++) 's$i'];
      repository.owned = ids.toSet();
      for (final id in ids) {
        await keepOld(id);
      }
      start();
      await _settle();
      expect(repository.versionChecks.map((ids) => ids.length), [100, 50]);
      expect(repository.fullReads, isEmpty);
    });
  });

  _testOnFakeClock('a copy that cannot be written stops the walk', () async {
    // Reading on would cost a full read of every strategy and keep none.
    repository.owned = {'one', 'two'};
    store = _UnwritableStore();
    start();
    await _settle();
    expect(repository.fullReads, ['one']);
  });

  _testOnFakeClock('a full read that answers after sign-out started writes nothing',
      () async {
    repository.owned = {'one'};
    final gate = Completer<void>();
    repository.fullReadGate = gate;
    final container = start();
    await _settle(pause: false);
    expect(repository.fullReads, ['one']);

    (container.read(authProvider.notifier) as _ReadyAuthProvider)
        .startSigningOut();
    _beginSession('account-a').endSessions();
    await store.deleteAllExcept(null);
    gate.complete();
    await _settle();

    expect(store.entryKeys, isEmpty);
  });

  _testOnFakeClock('a walk stopped by a dropped connection resumes when it reconnects',
      () async {
    repository.owned = {'one', 'two'};
    repository.unanswered = true;
    final gate = Completer<void>();
    repository.fullReadGate = gate;
    final container = start();
    await _settle(pause: false);
    container.read(_connected.notifier).state = false;
    gate.complete();
    await _settle();
    expect(repository.fullReads, ['one']);
    expect(store.keptStrategyIds(_scope), isEmpty);

    repository.unanswered = false;
    repository.fullReadGate = null;
    container.read(_connected.notifier).state = true;
    await _settle();
    await _settle();

    expect(store.keptStrategyIds(_scope), {'one', 'two'});
  });

  _testOnFakeClock('a strategy whose images did not all download is read again', () async {
    repository.owned = {'one'};
    media.failing = true;
    final container = start();
    await _settle();
    expect(store.keepsStrategy(_scope, 'one'), isTrue);
    expect(store.lastFullRefresh(_scope, 'one'), isNull);

    // The next connection walks again, and this time the images come.
    media.failing = false;
    container.read(_connected.notifier).state = false;
    await _settle(pause: false);
    container.read(_connected.notifier).state = true;
    await _settle();
    expect(repository.fullReads, ['one', 'one']);
    expect(store.lastFullRefresh(_scope, 'one'), isNotNull);
  });

  _testOnFakeClock('a reconnect while a read is still out walks again once it fails',
      () async {
    repository.owned = {'one'};
    final gate = Completer<void>();
    repository.fullReadGate = gate;
    repository.unansweredReads = 1;
    final container = start();
    await _settle(pause: false);
    expect(repository.fullReads, ['one']);

    // The socket drops and comes back while that read is still out...
    container.read(_connected.notifier).state = false;
    await _settle(pause: false);
    container.read(_connected.notifier).state = true;
    await _settle(pause: false);
    repository.fullReadGate = null;
    gate.complete();
    await _settle();
    await _settle();

    expect(store.keptStrategyIds(_scope), {'one'});
  });

  _testOnFakeClock('a strategy opened online goes ahead of the walk', () async {
    repository.owned = {'one', 'two'};
    final gate = Completer<void>();
    repository.listGate = gate;
    final container = start();
    container
        .read(strategyCopyRefresherProvider.notifier)
        .keepOpenedStrategy('opened');
    gate.complete();
    await _settle();
    expect(repository.fullReads.first, 'opened');
  });

  for (final (still, reads) in [
    ('still open', ['opened']),
    ('closed', <String>[]),
  ]) {
    _testOnFakeClock(
        'a strategy with an hour-old copy whose read was lost with the '
        'connection, $still when it is back, is read ${reads.length} times',
        () async {
      repository.owned = {'opened'};
      openInEditor = reads.firstOrNull;
      final hourAgo = DateTime.now().subtract(const Duration(hours: 1));
      await store.writeFullSnapshot(
        _scope,
        repository.answerFor('opened'),
        askedAt: hourAgo,
        arrivedAt: hourAgo,
      );
      await store.noteFullRefresh(_scope, 'opened', at: hourAgo);
      repository.unanswered = true;
      final container = start();
      container
          .read(strategyCopyRefresherProvider.notifier)
          .keepOpenedStrategy('opened');
      await _settle();

      container.read(_connected.notifier).state = false;
      await _settle();
      repository.unanswered = false;
      repository.fullReads.clear();
      final gate = repository.fullReadGate = Completer<void>();
      container.read(_connected.notifier).state = true;
      await _settle();
      gate.complete();
      await _settle();
      expect(repository.fullReads, reads);
    });
  }

  _testOnFakeClock(
      'an open strategy not read whole goes ahead of the library downloads '
      'still waiting when the connection is back', () async {
    repository.owned = {'one', 'two', 'three'};
    repository.unansweredReads = 1;
    final lists = repository.listGate = Completer<void>();
    final container = start();
    container
        .read(strategyCopyRefresherProvider.notifier)
        .keepOpenedStrategy('opened');
    await _settle();
    final gate = repository.fullReadGate = Completer<void>();
    lists.complete();
    await _settle();
    expect(repository.fullReads, ['opened', 'one']);

    container.read(_connected.notifier).state = false;
    await _settle();
    container.read(_connected.notifier).state = true;
    await _settle();
    gate.complete();
    await _settle();
    await _settle();
    expect(repository.fullReads.take(4), ['opened', 'one', 'opened', 'two']);
  });

  _testOnFakeClock('a full read made elsewhere is kept, and the walk does not repeat it',
      () async {
    repository.owned = {'moved'};
    final gate = Completer<void>();
    repository.listGate = gate;
    final container = start();
    await container.read(strategyCopyRefresherProvider.notifier).keepFullRead(
          repository.snapshotFor('moved'),
          scope: container.read(cloudCopyScopeProvider)!,
          askedAt: DateTime.now(),
          arrivedAt: DateTime.now(),
        );
    gate.complete();
    await _settle();

    expect(repository.fullReads, isEmpty);
    expect(store.keepsStrategy(_scope, 'moved'), isTrue);
    expect(store.lastFullRefresh(_scope, 'moved'), isNotNull);
    expect(
      media.cached['moved'],
      unorderedEquals(['picture', 'lineup-image']),
    );
  });
}

class _Editor extends RemoteEditorSnapshotNotifier {
  _Editor(this.activeStrategyPublicId);

  @override
  final String? activeStrategyPublicId;

  @override
  Future<RemoteEditorSnapshot?> build() async => null;
}

void _testOnFakeClock(String name, Future<void> Function() body) {
  test(name, () {
    fakeAsync((clock) {
      var ended = false;
      Object? error;
      StackTrace? stackTrace;
      body().then<void>((_) {}, onError: (Object e, StackTrace s) {
        error = e;
        stackTrace = s;
      }).whenComplete(() => ended = true);
      clock.elapse(const Duration(minutes: 1));
      if (error case final error?) Error.throwWithStackTrace(error, stackTrace!);
      expect(ended, isTrue, reason: 'The test was still waiting after a minute.');
    });
  });
}

Future<void> _settle({bool pause = true}) async {
  for (var i = 0; i < 20; i += 1) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  if (pause) await Future<void>.delayed(const Duration(seconds: 2));
}

class _Repository extends ConvexStrategyRepository {
  _Repository() : super(IcarusConvexApi(_UnusedTransport()));

  Set<String> owned = {};
  Set<String> sharedDirectly = {};
  Set<String> inSharedFolders = {};
  bool unanswered = false;

  /// How many of the next full reads go unanswered.
  int unansweredReads = 0;

  final failingReads = <String, Object>{};
  Completer<void>? listGate;

  /// While set, a full read waits for it before answering.
  Completer<void>? fullReadGate;
  final fullReads = <String>[];

  /// Each strategy's content version on the server (0 when unset).
  final versions = <String, int>{};

  /// The caller's role per strategy, when not the fixture's.
  final roles = <String, String>{};

  final gone = <String>{};

  /// While set, asking for content versions fails like this.
  Object? versionsError;

  /// How many of the next asks fail with [versionsError].
  int failingVersionChecks = 0;

  /// While set, asking for content versions waits for it.
  Completer<void>? versionsGate;
  final versionChecks = <List<String>>[];

  /// The full read of [id], with its content version only when asked for
  /// it, as the server answers.
  ConvexObject answerFor(String id, {bool withContentVersion = true}) {
    final answer = Map<String, Object?>.from(
      _renamed(
        fullAnswer(
          ['a', 'b'],
          elements: [imageRow('image', 'a', 'picture')],
          lineups: [lineupRow('lineup', 'b', 'lineup-image')],
          assets: [assetRow('picture'), assetRow('lineup-image')],
        ).toDart(),
        id,
      )! as Map,
    );
    final header = Map<String, Object?>.from(answer['header']! as Map);
    if (roles[id] case final role?) header['role'] = role;
    return ConvexValue.fromDart({
      ...answer,
      'header': header,
      if (withContentVersion) 'contentVersion': (versions[id] ?? 0).toDouble(),
    }) as ConvexObject;
  }

  @override
  Future<Map<String, CopiedVersion?>> fetchContentVersions(
    List<String> strategyPublicIds,
  ) async {
    versionChecks.add(strategyPublicIds);
    await versionsGate?.future;
    if (versionsError case final error?) throw error;
    if (failingVersionChecks > 0) {
      failingVersionChecks -= 1;
      throw TimeoutException('no answer');
    }
    return {
      for (final id in strategyPublicIds)
        id: gone.contains(id) ? null : copiedVersionOf(answerFor(id)),
    };
  }

  /// [value] with the fixture's strategy id swapped for [id].
  Object? _renamed(Object? value, String id) => switch (value) {
        Map() => {
            for (final entry in value.entries)
              entry.key:
                  (entry.key == 'publicId' && entry.value == 'strategy') ||
                          entry.key == 'strategyPublicId'
                      ? id
                      : _renamed(entry.value, id),
          },
        List() => [for (final item in value) _renamed(item, id)],
        _ => value,
      };

  @override
  Future<CloudLibraryInventory> fetchInventory() async {
    await listGate?.future;
    return (
      folders: <String, String?>{},
      strategies: {for (final id in owned) id: null},
    );
  }

  @override
  Future<List<CloudStrategyEntry>> fetchSharedStrategies() async =>
      [for (final id in sharedDirectly) _entry(id)];

  @override
  Future<List<CloudFolderEntry>> fetchFolders({String scope = 'owned'}) async =>
      inSharedFolders.isEmpty ? const [] : [_folder()];

  @override
  Future<List<CloudStrategyEntry>> fetchStrategiesForFolder(
    String? folderPublicId, {
    String scope = 'owned',
  }) async =>
      [for (final id in inSharedFolders) _entry(id)];

  @override
  Future<RemoteFullStrategySnapshot> fetchFullSnapshot(
    String strategyPublicId, {
    String? shareToken,
    bool forOfflineCopy = false,
  }) async {
    fullReads.add(strategyPublicId);
    await fullReadGate?.future;
    if (failingReads[strategyPublicId] case final error?) throw error;
    if (unanswered) throw TimeoutException('no answer');
    if (unansweredReads > 0) {
      unansweredReads -= 1;
      throw TimeoutException('no answer');
    }
    return snapshotFor(strategyPublicId, forOfflineCopy: forOfflineCopy);
  }

  RemoteFullStrategySnapshot snapshotFor(
    String strategyPublicId, {
    bool forOfflineCopy = true,
  }) {
    final answer = answerFor(
      strategyPublicId,
      withContentVersion: forOfflineCopy,
    );
    return RemoteFullStrategySnapshot(
      header: RemoteStrategyHeader(
        publicId: strategyPublicId,
        name: strategyPublicId,
        mapData: 'ascent',
        revision: 1,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
      pages: const [],
      elementsByPage: const {},
      lineupsByPage: const {},
      assetsById: {
        for (final id in ['picture', 'lineup-image'])
          id: RemoteImageAsset(
            publicId: id,
            fileExtension: '.png',
            width: null,
            height: null,
            url: 'https://images.example/$id.png',
            legacyStoragePath: null,
          ),
      },
      serverAnswer: answer,
    );
  }
}

CloudStrategyEntry _entry(String id) => (
      strategy: StrategyData(
        id: id,
        name: id,
        mapData: MapValue.ascent,
        versionNumber: 1,
        lastEdited: DateTime(2026),
        folderID: null,
      ),
      revision: 1,
      role: 'viewer',
      attackLabel: 'Attack',
      agentTypes: const [],
    );

CloudFolderEntry _folder() => (
      folder: Folder(
        name: 'Shared',
        id: 'shared-folder',
        dateCreated: DateTime(2026),
      ),
      role: 'viewer',
      strategyCount: 1,
      mapPeeks: const [],
      agentTypes: const [],
      newestEditAt: null,
    );

class _RecordingMediaCache extends CloudMediaCacheNotifier {
  final cached = <String, List<String>>{};

  /// While true, every download fails.
  bool failing = false;

  @override
  Future<bool> ensureAssetIdsCached({
    required String strategyId,
    required String strategyPublicId,
    required Map<String, RemoteImageAsset> assetsById,
    required Iterable<String> assetIds,
  }) async {
    if (failing) return false;
    cached[strategyId] = [...assetIds];
    return true;
  }
}

class _ReadyAuthProvider extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState(
        isLoading: false,
        isAuthenticated: true,
        isConvexUserReady: true,
        convexAuthStatus: ConvexAuthStatus.ready,
        user: User(
          id: 'account-a',
          appMetadata: const <String, dynamic>{},
          userMetadata: const <String, dynamic>{},
          aud: 'authenticated',
          createdAt: '2026-01-01T00:00:00.000Z',
        ),
      );

  /// Signing out: the status says so at once, and the account stays until
  /// the session is gone (see AuthProvider.signOut).
  void startSigningOut() =>
      state = state.copyWith(convexAuthStatus: ConvexAuthStatus.signedOut);

  void switchTo(String accountId) => state = state.copyWith(
        user: User(
          id: accountId,
          appMetadata: const <String, dynamic>{},
          userMetadata: const <String, dynamic>{},
          aud: 'authenticated',
          createdAt: '2026-01-01T00:00:00.000Z',
        ),
      );
}

class _UnusedTransport implements ConvexTransport {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _UnwritableStore extends MemoryCloudStrategyCopyStore {
  @override
  Future<void> writeFullSnapshot(
    CloudCopyScope scope,
    ConvexObject answer, {
    required DateTime askedAt,
    required DateTime arrivedAt,
  }) async {
    throw const FileSystemException('No space left on device');
  }
}
