import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/cloud_library_copy.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/collab/cloud_library_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/generated/generated.dart';
import 'package:icarus/collab/transport/convex_transport.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/domain/folder.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/remote_library_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';

import 'package:supabase_flutter/supabase_flutter.dart' show User;

import '../collab/subscribe_together_from_each.dart';

void main() {
  test('repository maps the typed folder tree into Icarus folders', () async {
    final transport = _RecordingTransport();
    final repository = ConvexStrategyRepository(IcarusConvexApi(transport));
    final firstTree = repository.watchAllFolders().first;
    await Future<void>.delayed(Duration.zero);

    transport.emitSubscription(
      'folders:listTree',
      ConvexValue.fromDart([
        {
          'publicId': 'folder-1',
          'name': 'Defaults',
          'iconId': 7,
          'iconCodePoint': 0xe2c7,
          'iconFontFamily': 'MaterialIcons',
          'iconFontPackage': null,
          'color': 'blue',
          'customColorValue': 0xff123456,
          'parentFolderPublicId': null,
          'createdAt': 1700000000000,
          'updatedAt': 1700000001000,
          'role': 'owner',
          'strategyCount': 2,
          'mapPeeks': ['haven', 'ascent'],
          'agentTypes': ['sova', 'jett', 'not-an-agent-yet'],
          'newestEditAt': 1700000002000,
        },
      ]),
    );

    final folders = await firstTree;
    expect(transport.subscriptionCount['folders:listTree'], 1);
    expect(transport.lastArgs['folders:listTree']?.toDart(), {
      'scope': 'all',
      'includeNewestEditAt': true,
    });
    expect(folders.single.folder.id, 'folder-1');
    expect(folders.single.folder.iconId, 7);
    expect(folders.single.folder.color, FolderColor.blue);
    expect(folders.single.folder.customColor?.toARGB32(), 0xff123456);
    expect(folders.single.role, 'owner');
    expect(folders.single.strategyCount, 2);
    expect(folders.single.mapPeeks, [MapValue.haven, MapValue.ascent]);
    // Unknown agent names from a newer server are skipped, not fatal.
    expect(folders.single.agentTypes, [AgentType.sova, AgentType.jett]);
    expect(
      folders.single.newestEditAt,
      DateTime.fromMillisecondsSinceEpoch(1700000002000),
    );
  });

  test('repository maps typed strategy rows into Icarus strategies', () async {
    final transport = _RecordingTransport();
    final repository = ConvexStrategyRepository(IcarusConvexApi(transport));
    final firstList = repository.watchStrategiesForFolder(null).first;
    await Future<void>.delayed(Duration.zero);

    transport.emitSubscription(
      'strategies:listForFolder',
      ConvexValue.fromDart([
        {
          'publicId': 'strategy-1',
          'name': 'A Split',
          'mapData': 'ascent',
          'folderPublicId': null,
          'revision': 4,
          'createdAt': 1700000000000,
          'updatedAt': 1700000001000,
          'themeProfileId': null,
          'themeOverridePalette': null,
          'role': 'owner',
          'attackLabel': 'Attack',
          'agentTypes': ['sova', 'not-an-agent-yet', 'jett'],
        },
      ]),
    );

    final entry = (await firstList).single;
    expect(transport.lastArgs['strategies:listForFolder']?.toDart(), {
      'scope': 'owned',
      'includeAgentTypes': true,
    });
    expect(entry.strategy.id, 'strategy-1');
    expect(entry.strategy.mapData, MapValue.ascent);
    expect(entry.strategy.folderID, isNull);
    expect(
      entry.strategy.lastEdited,
      DateTime.fromMillisecondsSinceEpoch(1700000001000),
    );
    expect(entry.revision, 4);
    expect(entry.role, 'owner');
    expect(entry.attackLabel, 'Attack');
    expect(entry.agentTypes, [AgentType.sova, AgentType.jett]);
  });

  test('a strategy on a map this build does not know leaves the list whole',
      () async {
    Map<String, Object?> row(String publicId, String mapData) => {
          'publicId': publicId,
          'name': publicId,
          'mapData': mapData,
          'folderPublicId': null,
          'revision': 0,
          'createdAt': 1700000000000,
          'updatedAt': 1700000001000,
          'themeProfileId': null,
          'themeOverridePalette': null,
          'role': 'editor',
          'attackLabel': 'Attack',
          'agentTypes': <String>[],
        };
    // A map newer than this build, or any string a peer with edit access
    // wrote: that strategy is left out, the rest still list.
    final rows = ConvexValue.fromDart([
      row('mine', 'ascent'),
      row('newer-map', 'some-future-map'),
      row('junk', 'x' * 10000),
      row('also-mine', 'summit'),
    ]);
    final transport = _RecordingTransport();
    final repository = ConvexStrategyRepository(IcarusConvexApi(transport));
    final folderList = repository.watchStrategiesForFolder(null).first;
    final sharedList = repository.watchSharedStrategies().first;
    await Future<void>.delayed(Duration.zero);
    transport.emitSubscription('strategies:listForFolder', rows);
    transport.emitSubscription('strategies:listSharedWithMe', rows);

    for (final list in [await folderList, await sharedList]) {
      expect(
        [for (final entry in list) entry.strategy.id],
        ['mine', 'also-mine'],
      );
    }
  });

  test('folder views share one cached tree subscription', () async {
    final repository = _CountingRepository();
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_ReadyAuthProvider.new),
        convexStrategyRepositoryProvider.overrideWithValue(repository),
      ],
    );
    addTearDown(container.dispose);

    final treeSubscription = container.listen(
      cloudFolderTreeProvider,
      (_, __) {},
      fireImmediately: true,
    );
    final allSubscription = container.listen(
      cloudAllFoldersProvider,
      (_, __) {},
      fireImmediately: true,
    );
    final childrenSubscription = container.listen(
      cloudFoldersProvider,
      (_, __) {},
      fireImmediately: true,
    );
    addTearDown(treeSubscription.close);
    addTearDown(allSubscription.close);
    addTearDown(childrenSubscription.close);
    await Future<void>.delayed(Duration.zero);

    expect(repository.folderWatchCount, 1);

    repository.folders.add([
      (
        folder: Folder(
          id: 'owned-root',
          name: 'Owned',
          dateCreated: DateTime(2026),
        ),
        role: 'owner',
        strategyCount: 0,
        mapPeeks: const [],
        agentTypes: const [],
        newestEditAt: null,
      ),
      (
        folder: Folder(
          id: 'shared-root',
          name: 'Shared',
          dateCreated: DateTime(2026),
        ),
        role: 'editor',
        strategyCount: 0,
        mapPeeks: const [],
        agentTypes: const [],
        newestEditAt: null,
      ),
    ]);
    for (var i = 0;
        i < 20 && container.read(cloudFoldersProvider).valueOrNull == null;
        i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }

    expect(
      container
          .read(cloudFoldersProvider)
          .valueOrNull
          ?.map((entry) => entry.folder.id),
      ['owned-root'],
    );
  });

  test('sign-out ignores an unauthenticated error from the stale stream',
      () async {
    final repository = _StrategyStreamRepository();
    final auth = _MutableAuthProvider();
    final providerErrors = <Object>[];
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(() => auth),
        convexStrategyRepositoryProvider.overrideWithValue(repository),
      ],
    );
    addTearDown(container.dispose);

    final subscription = container.listen(
      cloudStrategiesProvider,
      (_, next) {
        if (next case AsyncError(:final error)) {
          providerErrors.add(error);
        }
      },
      fireImmediately: true,
    );
    addTearDown(subscription.close);
    await Future<void>.delayed(Duration.zero);

    auth.signOutForTest();
    repository.strategies.addError(
      const ConvexFunctionException(
        code: ConvexErrorCode.unauthenticated,
        rawCode: 'UNAUTHENTICATED',
        message: 'Unauthenticated',
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(providerErrors.whereType<AssertionError>(), isEmpty);
    expect(auth.unauthenticatedReports, 0);
    expect(container.read(cloudStrategiesProvider).valueOrNull, isEmpty);
  });

  for (final (name, provider) in [
    ('folder tree', cloudFolderTreeProvider),
    (
      'strategy list',
      cloudStrategyListProvider(const CloudStrategyListing.owned(null)),
    ),
  ]) {
    test('the $name rebuilt and dropped before it starts raises nothing',
        () async {
      final errors = <Object>[];
      await runZonedGuarded(() async {
        final container = ProviderContainer(
          overrides: [
            authProvider.overrideWith(_SignedInAuthProvider.new),
            convexStrategyRepositoryProvider
                .overrideWithValue(_StrategyStreamRepository()),
            cloudLibraryCopyStoreProvider
                .overrideWithValue(MemoryCloudLibraryCopyStore()),
            cloudCopyDeploymentUrlProvider
                .overrideWithValue('https://dev.convex.cloud'),
          ],
        );
        final subscription = container.listen(provider, (_, __) {});
        await Future<void>.delayed(Duration.zero);

        container.invalidate(provider);
        container.read(provider);
        container.invalidate(provider);
        await Future<void>.delayed(Duration.zero);

        subscription.close();
        container.dispose();
      }, (error, _) => errors.add(error));

      expect(errors, isEmpty);
    });

    test('a refusal that arrives after the $name is rebuilt raises nothing',
        () async {
      final repository = _StrategyStreamRepository();
      final errors = <Object>[];
      await runZonedGuarded(() async {
        final container = ProviderContainer(
          overrides: [
            authProvider.overrideWith(_ReadyAuthProvider.new),
            convexStrategyRepositoryProvider.overrideWithValue(repository),
          ],
        );
        container
            .read(cloudLibrarySectionProvider.notifier)
            .select(CloudLibrarySection.sharedWithMe);
        final subscription = container.listen(provider, (_, __) {});
        await Future<void>.delayed(Duration.zero);

        container.invalidate(provider);
        container.read(provider);
        for (final list in [repository.folders, repository.strategies]) {
          list.addError(
            const ConvexFunctionException(
              code: ConvexErrorCode.forbidden,
              rawCode: 'FORBIDDEN',
              message: 'Forbidden',
            ),
          );
        }
        await Future<void>.delayed(Duration.zero);

        subscription.close();
        container.dispose();
      }, (error, _) => errors.add(error));

      expect(errors, isEmpty);
    });
  }
}

class _SignedInAuthProvider extends AuthProvider {
  @override
  AppAuthState build() => const AppAuthState(
        isLoading: false,
        isAuthenticated: true,
        isConvexUserReady: true,
        convexAuthStatus: ConvexAuthStatus.ready,
        user: User(
          id: 'user-a',
          appMetadata: <String, dynamic>{},
          userMetadata: <String, dynamic>{},
          aud: 'authenticated',
          createdAt: '2026-10-01T00:00:00.000Z',
        ),
      );
}

class _ReadyAuthProvider extends AuthProvider {
  @override
  AppAuthState build() => const AppAuthState(
        isLoading: false,
        isAuthenticated: true,
        isConvexUserReady: true,
        convexAuthStatus: ConvexAuthStatus.ready,
        user: null,
      );
}

class _CountingRepository extends ConvexStrategyRepository {
  _CountingRepository() : super(IcarusConvexApi(_RecordingTransport()));

  final folders = StreamController<List<CloudFolderEntry>>.broadcast();
  int folderWatchCount = 0;

  @override
  Stream<List<CloudFolderEntry>> watchAllFolders() {
    folderWatchCount += 1;
    return folders.stream;
  }
}

class _StrategyStreamRepository extends ConvexStrategyRepository {
  _StrategyStreamRepository()
      : strategies =
            StreamController<List<CloudStrategyEntry>>.broadcast(sync: true),
        super(IcarusConvexApi(_RecordingTransport()));

  final StreamController<List<CloudStrategyEntry>> strategies;
  final folders =
      StreamController<List<CloudFolderEntry>>.broadcast(sync: true);

  @override
  Stream<List<CloudFolderEntry>> watchAllFolders() => folders.stream;

  @override
  Stream<List<CloudStrategyEntry>> watchSharedStrategies() =>
      strategies.stream;

  @override
  Stream<List<CloudStrategyEntry>> watchStrategiesForFolder(
    String? folderPublicId, {
    String scope = 'owned',
  }) {
    return strategies.stream;
  }
}

class _MutableAuthProvider extends AuthProvider {
  int unauthenticatedReports = 0;

  @override
  AppAuthState build() => const AppAuthState(
        isLoading: false,
        isAuthenticated: true,
        isConvexUserReady: true,
        convexAuthStatus: ConvexAuthStatus.ready,
        user: null,
      );

  void signOutForTest() {
    state = AppAuthState.fromSession(
      null,
      isLoading: false,
      isConvexUserReady: false,
      convexAuthStatus: ConvexAuthStatus.signedOut,
    );
  }

  @override
  Future<void> reportConvexUnauthenticated({
    required String source,
    Object? error,
    StackTrace? stackTrace,
  }) async {
    unauthenticatedReports++;
  }
}

class _RecordingTransport
    with SubscribeTogetherFromEach
    implements ConvexTransport {
  final subscriptionCount = <String, int>{};
  final lastArgs = <String, ConvexObject>{};
  final _subscriptions = <String, StreamController<ConvexValue>>{};

  @override
  Future<ConvexValue> action(String name, ConvexObject args) =>
      throw UnimplementedError();

  @override
  Future<ConvexValue> mutation(String name, ConvexObject args) =>
      throw UnimplementedError();

  @override
  Future<ConvexValue> query(String name, ConvexObject args) =>
      throw UnimplementedError();

  @override
  Stream<ConvexValue> subscribe(String name, ConvexObject args) {
    subscriptionCount.update(name, (count) => count + 1, ifAbsent: () => 1);
    lastArgs[name] = args;
    return _subscriptions
        .putIfAbsent(name, StreamController<ConvexValue>.broadcast)
        .stream;
  }

  void emitSubscription(String name, ConvexValue value) {
    _subscriptions[name]!.add(value);
  }
}
