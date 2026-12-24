import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/cloud_media_models.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/collab/replay_capture_record.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/remote_library_provider.dart';
import 'package:icarus/providers/collab/replay_capture_queue_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/open_seen.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/text_draft_provider.dart';
import 'package:icarus/services/cloud_sign_out_coordinator.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets('cancel keeps durable inactive strategy and media work signed in',
      (tester) async {
    var rawSignOuts = 0;
    var editorCloses = 0;
    final container = _container(
      opQueue: _pendingQueue(),
      mediaQueue: _pendingMedia(),
      rawSignOut: () async {
        rawSignOuts += 1;
        return true;
      },
      closeEditor: () async => editorCloses += 1,
    );
    addTearDown(container.dispose);
    await _pumpHarness(tester, container);

    await tester.tap(find.text('Request sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Cloud work is still waiting'), findsOneWidget);
    expect(
      find.textContaining('3 saved changes across 3 strategies'),
      findsOneWidget,
    );
    expect(find.textContaining('remains on this device'), findsOneWidget);
    expect(find.textContaining('same account signs in again'), findsOneWidget);
    expect(find.textContaining('Bind retake'), findsOneWidget);
    expect(find.textContaining('Ascent execute'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(rawSignOuts, 0);
    expect(editorCloses, 0);
  });

  testWidgets(
      'confirmed sign out closes the cloud editor without clearing work',
      (tester) async {
    var rawSignOuts = 0;
    var editorCloses = 0;
    final opQueue = _pendingQueue();
    final mediaQueue = _pendingMedia();
    final container = _container(
      opQueue: opQueue,
      mediaQueue: mediaQueue,
      rawSignOut: () async {
        rawSignOuts += 1;
        return true;
      },
      closeEditor: () async => editorCloses += 1,
    );
    addTearDown(container.dispose);
    await _pumpHarness(tester, container);

    await tester.tap(find.text('Request sign out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign Out Anyway'));
    await tester.pumpAndSettle();

    expect(editorCloses, 1);
    expect(rawSignOuts, 1);
    expect(opQueue.accountOutbox.workCount, 2);
    expect(mediaQueue.jobs, hasLength(1));
  });

  testWidgets('failed local persistence blocks sign out on screen',
      (tester) async {
    var rawSignOuts = 0;
    final container = _container(
      preparation: () async => throw StateError('disk full'),
      rawSignOut: () async {
        rawSignOuts += 1;
        return true;
      },
    );
    addTearDown(container.dispose);
    await _pumpHarness(tester, container);

    await tester.tap(find.text('Request sign out'));
    await tester.pumpAndSettle();
    expect(find.text("Can't sign out yet"), findsOneWidget);
    expect(
      find.textContaining('could not confirm that all pending cloud work'),
      findsOneWidget,
    );
    expect(find.text('Sign Out Anyway'), findsNothing);
    expect(rawSignOuts, 0);
  });

  testWidgets('preparation commits drafts and asks both outboxes to persist',
      (tester) async {
    final strategy = _PreparingCloudStrategy();
    final media = _PreparingMediaQueue();
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(_SignedInAuth.new),
      strategyProvider.overrideWith(() => strategy),
      strategySaveStateProvider.overrideWith(_CleanSaveState.new),
      strategyOpQueueProvider.overrideWith(
        () => _FixedOpQueue(const StrategyOpQueueState(
          accountId: 'account-a',
          durableLoaded: true,
        )),
      ),
      cloudMediaUploadQueueProvider.overrideWith(() => media),
      cloudEditorCloseProvider.overrideWithValue(() async {}),
      rawSignOutProvider.overrideWithValue(() async => true),
      cloudStrategyNamesProvider.overrideWithValue(const {}),
    ]);
    addTearDown(container.dispose);
    container
        .read(textDraftProvider.notifier)
        .setDraft('draft-no-longer-mounted', 'last thought');
    await _pumpHarness(tester, container);

    await tester.tap(find.text('Request sign out'));
    await tester.pumpAndSettle();

    expect(strategy.forceSaveCount, 1);
    expect(media.retryCount, 1);
    expect(container.read(textDraftProvider), isEmpty);
    expect(find.text('Sign out?'), findsOneWidget);
  });

  testWidgets('an unreliable durable outbox blocks sign out', (tester) async {
    var rawSignOuts = 0;
    final container = _container(
      opQueue: const StrategyOpQueueState(
        accountId: 'account-a',
        durableLoaded: true,
        hasDurabilityFailure: true,
      ),
      rawSignOut: () async {
        rawSignOuts += 1;
        return true;
      },
    );
    addTearDown(container.dispose);
    await _pumpHarness(tester, container);

    await tester.tap(find.text('Request sign out'));
    await tester.pumpAndSettle();
    expect(find.text("Can't sign out yet"), findsOneWidget);
    expect(rawSignOuts, 0);
  });

  testWidgets('normal sign out still asks for explicit confirmation',
      (tester) async {
    var rawSignOuts = 0;
    final container = _container(
      rawSignOut: () async {
        rawSignOuts += 1;
        return true;
      },
    );
    addTearDown(container.dispose);
    await _pumpHarness(tester, container);

    await tester.tap(find.text('Request sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Sign out?'), findsOneWidget);
    await tester.tap(find.text('Sign Out'));
    await tester.pumpAndSettle();
    expect(rawSignOuts, 1);
  });

  testWidgets('a replay capture not yet in the cloud keeps the warning',
      (tester) async {
    var rawSignOuts = 0;
    final container = _container(
      captures: ReplayCaptureQueueState(captures: [
        ReplayCaptureRecord(
          id: 'capture',
          accountId: 'account-a',
          strategyId: 'replay-strategy',
          clientId: 'client',
          strategyName: 'Lotus replay',
          mapData: 'lotus',
          folderId: null,
          themeProfileId: null,
          index: 0,
          createsStrategy: true,
          createdAt: DateTime(2026, 10, 13),
          pageId: 'page',
          pageName: 'Round 1 · 0:10',
          isAttack: true,
          settings: const {},
          pageOpId: 'op',
          items: const [],
        ),
      ]),
      rawSignOut: () async {
        rawSignOuts += 1;
        return true;
      },
    );
    addTearDown(container.dispose);
    await _pumpHarness(tester, container);

    await tester.tap(find.text('Request sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Cloud work is still waiting'), findsOneWidget);
    expect(find.textContaining('Lotus replay'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(rawSignOuts, 0);
  });

  for (final (what, unreadable) in [
    (
      'a saved change',
      const StrategyOpQueueState(
        accountId: 'account-a',
        durableLoaded: true,
        loadIssues: [
          DurableOutboxLoadIssue(storageKey: 'old', error: 'bad record'),
        ],
      ),
    ),
    ('a replay capture', null),
  ]) {
    testWidgets(
        'when $what cannot be read, signing out warns that it may not be in '
        'the cloud, and goes ahead only when told to', (tester) async {
      var rawSignOuts = 0;
      final container = _container(
        opQueue: unreadable ??
            const StrategyOpQueueState(
              accountId: 'account-a',
              durableLoaded: true,
            ),
        captures: ReplayCaptureQueueState(
          unreadable: unreadable == null ? 1 : 0,
        ),
        rawSignOut: () async {
          rawSignOuts += 1;
          return true;
        },
      );
      addTearDown(container.dispose);
      await _pumpHarness(tester, container);

      await tester.tap(find.text('Request sign out'));
      await tester.pumpAndSettle();
      expect(find.textContaining('may not have reached the cloud'),
          findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(rawSignOuts, 0);

      await tester.tap(find.text('Request sign out'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign Out Anyway'));
      await tester.pumpAndSettle();
      expect(rawSignOuts, 1);
    });
  }

  testWidgets(
      'an edit that is only on the canvas blocks sign out, though a picture '
      'of the strategy waits to upload', (tester) async {
    var rawSignOuts = 0;
    final container = _container(
      mediaQueue: _pendingMedia('active-strategy'),
      saveState: _EditOnlyOnCanvas.new,
      rawSignOut: () async {
        rawSignOuts += 1;
        return true;
      },
    );
    addTearDown(container.dispose);
    await _pumpHarness(tester, container);

    await tester.tap(find.text('Request sign out'));
    await tester.pumpAndSettle();
    expect(find.text("Can't sign out yet"), findsOneWidget);
    expect(rawSignOuts, 0);
  });

  testWidgets('a replay capture this device could not store blocks sign out',
      (tester) async {
    final container = _container(
      captures: const ReplayCaptureQueueState(
        stuck: {'capture-1': ReplayCaptureStuckCause.device},
      ),
    );
    addTearDown(container.dispose);
    await _pumpHarness(tester, container);

    await tester.tap(find.text('Request sign out'));
    await tester.pumpAndSettle();
    expect(find.text("Can't sign out yet"), findsOneWidget);
  });

  testWidgets('another account media is not shown or relabeled',
      (tester) async {
    final otherAccountMedia = CloudMediaUploadQueueState(
      jobs: [
        CloudMediaUploadJob(
          jobId: 'account-b-media',
          accountId: 'account-b',
          strategyPublicId: 'account-b-strategy',
          assetPublicId: 'account-b-media',
          fileExtension: 'png',
          mimeType: 'image/png',
          referenceDurable: true,
          updatedAt: DateTime.utc(2026),
        ),
      ],
      isProcessing: false,
    );
    final container = _container(mediaQueue: otherAccountMedia);
    addTearDown(container.dispose);
    await _pumpHarness(tester, container);

    await tester.tap(find.text('Request sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Sign out?'), findsOneWidget);
    expect(find.text('Cloud work is still waiting'), findsNothing);
    expect(find.textContaining('account-b'), findsNothing);
  });

  testWidgets(
      'a close of the open cloud strategy that gives way blocks sign out on '
      'screen, keeps the editor, and never signs out', (tester) async {
    var rawSignOuts = 0;
    final container = _container(
      rawSignOut: () async {
        rawSignOuts += 1;
        return true;
      },
      strategy: _ClosesNothing.new,
      closesTheRealEditor: true,
    );
    addTearDown(container.dispose);
    await _pumpHarness(tester, container);

    await tester.tap(find.text('Request sign out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign Out'));
    await tester.pumpAndSettle();

    expect(find.text("Can't sign out yet"), findsOneWidget);
    expect(rawSignOuts, 0);
    expect(container.read(strategyProvider).strategyId, 'active-strategy');
  });

  testWidgets('raw sign-out failure does not report success or navigate',
      (tester) async {
    var editorCloses = 0;
    final container = _container(
      rawSignOut: () async => false,
      closeEditor: () async => editorCloses += 1,
    );
    addTearDown(container.dispose);
    await _pumpHarness(tester, container);

    await tester.tap(find.text('Request sign out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign Out'));
    await tester.pumpAndSettle();

    expect(editorCloses, 1);
    expect(find.text('Sign out failed'), findsOneWidget);
    expect(find.text('Request sign out'), findsOneWidget);
  });
}

StrategyOpQueueState _pendingQueue() {
  return const StrategyOpQueueState(
    accountId: 'account-a',
    durableLoaded: true,
    accountOutbox: AccountStrategyOutboxSummary(
      accountId: 'account-a',
      strategies: {
        'active-strategy': StrategyOutboxSummary(
          strategyPublicId: 'active-strategy',
          queuedCount: 1,
          inFlightCount: 0,
          pausedCount: 0,
          attentionCount: 0,
          successorCount: 0,
        ),
        'closed-strategy': StrategyOutboxSummary(
          strategyPublicId: 'closed-strategy',
          queuedCount: 1,
          inFlightCount: 0,
          pausedCount: 0,
          attentionCount: 0,
          successorCount: 0,
        ),
      },
    ),
  );
}

CloudMediaUploadQueueState _pendingMedia([
  String strategyId = 'media-strategy',
]) {
  return CloudMediaUploadQueueState(
    jobs: [
      CloudMediaUploadJob(
        jobId: 'media-one',
        accountId: 'account-a',
        strategyPublicId: strategyId,
        assetPublicId: 'media-one',
        fileExtension: 'png',
        mimeType: 'image/png',
        referenceDurable: true,
        updatedAt: DateTime.utc(2026),
      ),
    ],
    isProcessing: false,
  );
}

ProviderContainer _container({
  StrategyOpQueueState opQueue = const StrategyOpQueueState(
    accountId: 'account-a',
    durableLoaded: true,
  ),
  CloudMediaUploadQueueState mediaQueue = const CloudMediaUploadQueueState(
    jobs: [],
    isProcessing: false,
  ),
  CloudSignOutPreparation? preparation,
  RawSignOut? rawSignOut,
  CloudEditorClose? closeEditor,
  StrategyProvider Function() strategy = _ActiveCloudStrategy.new,
  bool closesTheRealEditor = false,
  ReplayCaptureQueueState captures = const ReplayCaptureQueueState(),
  StrategySaveStateNotifier Function() saveState = _CleanSaveState.new,
}) {
  return ProviderContainer(overrides: [
    replayCaptureQueueProvider.overrideWith(() => _FixedCaptures(captures)),
    authProvider.overrideWith(_SignedInAuth.new),
    strategyProvider.overrideWith(strategy),
    strategySaveStateProvider.overrideWith(saveState),
    strategyOpQueueProvider.overrideWith(() => _FixedOpQueue(opQueue)),
    cloudMediaUploadQueueProvider.overrideWith(
      () => _FixedMediaQueue(mediaQueue),
    ),
    cloudSignOutPreparationProvider.overrideWithValue(
      preparation ?? () async {},
    ),
    rawSignOutProvider.overrideWithValue(rawSignOut ?? () async => true),
    if (!closesTheRealEditor)
      cloudEditorCloseProvider.overrideWithValue(closeEditor ?? () async {}),
    cloudStrategyNamesProvider.overrideWithValue(const {
      'active-strategy': 'Active strategy',
      'closed-strategy': 'Bind retake',
      'media-strategy': 'Ascent execute',
    }),
  ]);
}

Future<void> _pumpHarness(
  WidgetTester tester,
  ProviderContainer container,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const ShadApp(home: _SignOutHarness()),
    ),
  );
}

class _FixedCaptures extends ReplayCaptureQueue {
  _FixedCaptures(this.fixed);

  final ReplayCaptureQueueState fixed;

  @override
  ReplayCaptureQueueState build() => fixed;
}

class _SignOutHarness extends ConsumerWidget {
  const _SignOutHarness();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: Center(
        child: ShadButton(
          onPressed: () => unawaited(
            ref.read(cloudSignOutRequestProvider)(context),
          ),
          child: const Text('Request sign out'),
        ),
      ),
    );
  }
}

class _SignedInAuth extends AuthProvider {
  @override
  AppAuthState build() => const AppAuthState(
        isLoading: false,
        isAuthenticated: true,
        isConvexUserReady: true,
        convexAuthStatus: ConvexAuthStatus.ready,
        user: User(
          id: 'account-a',
          appMetadata: <String, dynamic>{},
          userMetadata: <String, dynamic>{},
          aud: 'authenticated',
          createdAt: '2026-01-01T00:00:00.000Z',
        ),
      );
}

class _ActiveCloudStrategy extends StrategyProvider {
  @override
  StrategyState build() => const StrategyState(
        strategyId: 'active-strategy',
        strategyName: 'Active strategy',
        source: StrategySource.cloud,
        storageDirectory: null,
        isOpen: true,
      );
}

class _ClosesNothing extends _ActiveCloudStrategy {
  @override
  CloseChange closeStrategy({required OpenSeen asked}) => const GaveWay();
}

class _PreparingCloudStrategy extends _ActiveCloudStrategy {
  int forceSaveCount = 0;

  @override
  Future<void> forceSaveNow(String id) async {
    forceSaveCount += 1;
  }
}

class _CleanSaveState extends StrategySaveStateNotifier {
  @override
  StrategySaveState build() => const StrategySaveState(
        isDirty: false,
        isSaving: false,
        hasPendingCloudSync: false,
        cloudSyncError: null,
        hasPendingMediaSync: false,
        mediaSyncErrorCount: 0,
        lastPersistedAt: null,
      );
}

class _EditOnlyOnCanvas extends _CleanSaveState {
  @override
  StrategySaveState build() => const StrategySaveState(
        isDirty: true,
        isSaving: false,
        hasPendingCloudSync: false,
        cloudSyncError: null,
        hasPendingMediaSync: true,
        mediaSyncErrorCount: 0,
        lastPersistedAt: null,
        storeOwned: StoreOwnedSave(
          canvasAheadOfStore: true,
          storeAheadOfServer: StoreMatchesServer(),
        ),
      );
}

class _FixedOpQueue extends StrategyOpQueueNotifier {
  _FixedOpQueue(this.initialState);

  final StrategyOpQueueState initialState;

  @override
  StrategyOpQueueState build() => initialState;
}

class _FixedMediaQueue extends CloudMediaUploadQueueNotifier {
  _FixedMediaQueue(this.initialState);

  final CloudMediaUploadQueueState initialState;

  @override
  CloudMediaUploadQueueState build() => initialState;
}

class _PreparingMediaQueue extends CloudMediaUploadQueueNotifier {
  int retryCount = 0;

  @override
  CloudMediaUploadQueueState build() => const CloudMediaUploadQueueState(
        jobs: [],
        isProcessing: false,
      );

  @override
  Future<void> retryNow({bool ignoreBackoff = false}) async {
    retryCount += 1;
  }
}
