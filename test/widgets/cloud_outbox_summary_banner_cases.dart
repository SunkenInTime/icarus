import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/cloud_sync_error_message.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/collab/replay_capture_record.dart';
import 'package:icarus/const/update_checker.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/client_upgrade_required_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/remote_library_provider.dart';
import 'package:icarus/providers/collab/replay_capture_queue_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/desktop_update_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/update_status_provider.dart';
import 'package:icarus/widgets/cloud_outbox_summary_banner.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets('closed-strategy attention is visible with no editor open',
      (tester) async {
    String? openedStrategy;
    final container = _container(
      queue: const StrategyOpQueueState(
        accountId: 'account-a',
        durableLoaded: true,
        accountOutbox: AccountStrategyOutboxSummary(
          accountId: 'account-a',
          strategies: {
            'strategy-needs-review': StrategyOutboxSummary(
              strategyPublicId: 'strategy-needs-review',
              queuedCount: 0,
              inFlightCount: 0,
              pausedCount: 1,
              attentionCount: 0,
              successorCount: 0,
              reason: 'ClientException: socket failed, bearer=secret',
            ),
          },
        ),
      ),
    );
    addTearDown(container.dispose);

    await _pump(
      tester,
      container,
      CloudOutboxSummaryBanner(
        onOpenStrategy: (id) => openedStrategy = id,
      ),
    );

    expect(find.byKey(const ValueKey('cloud-outbox-summary')), findsOneWidget);
    expect(find.text('Cloud work needs attention'), findsOneWidget);
    expect(find.textContaining('Haven retake'), findsOneWidget);
    expect(find.text('Haven retake: review sync'), findsOneWidget);
    expect(find.textContaining('ClientException'), findsNothing);
    expect(find.textContaining('bearer=secret'), findsNothing);
    await tester.tap(find.textContaining('Haven retake'));
    expect(openedStrategy, 'strategy-needs-review');
  });

  testWidgets('a deleted strategy offers Discard instead of review',
      (tester) async {
    final queue = _Queue(const StrategyOpQueueState(
      accountId: 'account-a',
      durableLoaded: true,
      accountOutbox: AccountStrategyOutboxSummary(
        accountId: 'account-a',
        deletedStrategies: {'gone': 2},
      ),
    ));
    final media = _MediaQueue();
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(() => _ReadyAuth(true)),
      libraryWorkspaceProvider
          .overrideWith(() => _Workspace(LibraryWorkspace.cloud)),
      cloudLibrarySectionProvider
          .overrideWith(() => _CloudSection(CloudLibrarySection.home)),
      strategyOpQueueProvider.overrideWith(() => queue),
      cloudMediaUploadQueueProvider.overrideWith(() => media),
      convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
      cloudStrategyNamesProvider.overrideWithValue(const {}),
    ]);
    addTearDown(container.dispose);
    await _pump(tester, container, const CloudOutboxSummaryBanner());

    expect(find.text('Cloud work needs attention'), findsOneWidget);
    expect(
      find.textContaining('2 unsent changes to a strategy that was deleted'),
      findsOneWidget,
    );
    await tester.tap(find.text('Discard changes to the deleted strategy'));
    await tester.pump();

    expect(queue.discarded, ['gone']);
    expect(media.cleared, ['gone']);
  });

  testWidgets('queued closed-strategy work is visible while offline',
      (tester) async {
    final container = _container(
      connected: false,
      queue: const StrategyOpQueueState(
        accountId: 'account-a',
        durableLoaded: true,
        accountOutbox: AccountStrategyOutboxSummary(
          accountId: 'account-a',
          strategies: {
            'closed': StrategyOutboxSummary(
              strategyPublicId: 'closed',
              queuedCount: 2,
              inFlightCount: 0,
              pausedCount: 0,
              attentionCount: 0,
              successorCount: 0,
            ),
          },
        ),
      ),
    );
    addTearDown(container.dispose);
    await _pump(tester, container, const CloudOutboxSummaryBanner());
    await tester.pump();

    expect(find.text('Working offline'), findsOneWidget);
    expect(find.textContaining('2 saved changes'), findsOneWidget);
    expect(find.textContaining('waiting on this device'), findsOneWidget);
  });

  testWidgets('pending shared-strategy work is visible in Shared With Me',
      (tester) async {
    final container = _container(
      section: CloudLibrarySection.sharedWithMe,
      queue: const StrategyOpQueueState(
        accountId: 'account-a',
        durableLoaded: true,
        accountOutbox: AccountStrategyOutboxSummary(
          accountId: 'account-a',
          strategies: {
            'shared-strategy': StrategyOutboxSummary(
              strategyPublicId: 'shared-strategy',
              queuedCount: 1,
              inFlightCount: 0,
              pausedCount: 0,
              attentionCount: 0,
              successorCount: 0,
            ),
          },
        ),
      ),
    );
    addTearDown(container.dispose);
    await _pump(tester, container, const CloudOutboxSummaryBanner());

    expect(find.byKey(const ValueKey('cloud-outbox-summary')), findsOneWidget);
    expect(find.text('Syncing cloud work'), findsOneWidget);
    expect(find.textContaining('1 saved change'), findsOneWidget);
  });

  testWidgets('another account work is absent from this account library',
      (tester) async {
    final container = _container(
      queue: const StrategyOpQueueState(
        accountId: 'account-b',
        durableLoaded: true,
        accountOutbox: AccountStrategyOutboxSummary(accountId: 'account-b'),
      ),
    );
    addTearDown(container.dispose);
    await _pump(tester, container, const CloudOutboxSummaryBanner());

    expect(
      find.byKey(const ValueKey('cloud-outbox-summary')),
      findsNothing,
    );
  });

  testWidgets('a refused replay capture asks for Retry or Discard',
      (tester) async {
    final container = _container(
      queue: const StrategyOpQueueState(
        accountId: 'account-a',
        durableLoaded: true,
      ),
      captures: [
        _capture('account-a', failure: CaptureFailureKind.refused),
        _capture('account-b'),
      ],
    );
    addTearDown(container.dispose);

    await _pump(tester, container, const CloudOutboxSummaryBanner());

    expect(find.text('Cloud work needs attention'), findsOneWidget);
    expect(find.textContaining('1 saved change needs review'), findsOneWidget);
    expect(find.text('Discard replay capture'), findsOneWidget);
    await tester.tap(find.text('Retry replay capture'));
    expect(
      (container.read(replayCaptureQueueProvider.notifier) as _Captures)
          .retried,
      ['capture-account-a'],
    );
  });

  testWidgets('a replay capture on its way counts as syncing work',
      (tester) async {
    final container = _container(
      queue: const StrategyOpQueueState(
        accountId: 'account-a',
        durableLoaded: true,
      ),
      captures: [_capture('account-a')],
    );
    addTearDown(container.dispose);

    await _pump(tester, container, const CloudOutboxSummaryBanner());

    expect(find.text('Syncing cloud work'), findsOneWidget);
    expect(find.textContaining('1 saved change is being sent'), findsOneWidget);
  });

  testWidgets('outbox banner stays absent from the local workspace',
      (tester) async {
    final container = _container(
      workspace: LibraryWorkspace.local,
      queue: const StrategyOpQueueState(
        accountId: 'account-a',
        durableLoaded: true,
        accountOutbox: AccountStrategyOutboxSummary(
          accountId: 'account-a',
          strategies: {
            'closed': StrategyOutboxSummary(
              strategyPublicId: 'closed',
              queuedCount: 1,
              inFlightCount: 0,
              pausedCount: 0,
              attentionCount: 0,
              successorCount: 0,
            ),
          },
        ),
      ),
    );
    addTearDown(container.dispose);
    await _pump(tester, container, const CloudOutboxSummaryBanner());

    expect(
      find.byKey(const ValueKey('cloud-outbox-summary')),
      findsNothing,
    );
  });

  testWidgets('auth-paused work shows the reason instead of syncing',
      (tester) async {
    final container = _container(
      authReady: false,
      queue: const StrategyOpQueueState(
        accountId: 'account-a',
        durableLoaded: true,
        accountOutbox: AccountStrategyOutboxSummary(
          accountId: 'account-a',
          strategies: {
            'closed': StrategyOutboxSummary(
              strategyPublicId: 'closed',
              queuedCount: 1,
              inFlightCount: 0,
              pausedCount: 0,
              attentionCount: 0,
              successorCount: 0,
            ),
          },
        ),
      ),
    );
    addTearDown(container.dispose);
    await _pump(tester, container, const CloudOutboxSummaryBanner());

    expect(find.text('Cloud work needs attention'), findsOneWidget);
    expect(find.textContaining('Reconnect this account'), findsOneWidget);
    expect(find.text('Syncing cloud work'), findsNothing);
  });

  group('work on this device this build cannot read', () {
    const unreadable = [
      DurableOutboxLoadIssue(storageKey: 'account-a|gone|x', error: 'broken'),
    ];

    testWidgets('alone, is said to be kept and asks for nothing',
        (tester) async {
      final container = _container(
        queue: const StrategyOpQueueState(
          accountId: 'account-a',
          durableLoaded: true,
          loadIssues: unreadable,
        ),
      );
      addTearDown(container.dispose);
      await _pump(tester, container, const CloudOutboxSummaryBanner());

      expect(find.text("Some saved work can't be read"), findsOneWidget);
      expect(find.textContaining('It stays here'), findsOneWidget);
      expect(find.text('Cloud work needs attention'), findsNothing);
      expect(find.textContaining('review'), findsNothing);
      expect(find.byType(ShadButton), findsNothing);
    });

    testWidgets('a write that failed is said to be a write that failed',
        (tester) async {
      final container = _container(
        queue: const StrategyOpQueueState(
          accountId: 'account-a',
          durableLoaded: true,
          hasDurabilityFailure: true,
        ),
      );
      addTearDown(container.dispose);
      await _pump(tester, container, const CloudOutboxSummaryBanner());

      expect(find.text('Cloud work needs attention'), findsOneWidget);
      expect(find.textContaining("couldn't confirm"), findsOneWidget);
      expect(find.textContaining("can't read"), findsNothing);
    });

    testWidgets('does not hide work that does need the player',
        (tester) async {
      final container = _container(
        queue: const StrategyOpQueueState(
          accountId: 'account-a',
          durableLoaded: true,
          loadIssues: unreadable,
          accountOutbox: AccountStrategyOutboxSummary(
            accountId: 'account-a',
            strategies: {
              'strategy-needs-review': StrategyOutboxSummary(
                strategyPublicId: 'strategy-needs-review',
                queuedCount: 0,
                inFlightCount: 0,
                pausedCount: 1,
                attentionCount: 0,
                successorCount: 0,
              ),
            },
          ),
        ),
      );
      addTearDown(container.dispose);
      await _pump(tester, container, const CloudOutboxSummaryBanner());

      expect(find.text('Cloud work needs attention'), findsOneWidget);
      expect(
        find.textContaining('1 saved change needs review across 1 strategy.'),
        findsOneWidget,
      );
      expect(find.textContaining('It stays here'), findsOneWidget);
      expect(find.text('Haven retake: review'), findsOneWidget);
    });
  });

  group('when the server needs a newer Icarus', () {
    const twoQueued = AccountStrategyOutboxSummary(
      accountId: 'account-a',
      strategies: {
        'closed': StrategyOutboxSummary(
          strategyPublicId: 'closed',
          queuedCount: 2,
          inFlightCount: 0,
          pausedCount: 0,
          attentionCount: 0,
          successorCount: 0,
        ),
      },
    );
    const queued = StrategyOpQueueState(
      accountId: 'account-a',
      durableLoaded: true,
      accountOutbox: twoQueued,
    );

    testWidgets('held work never claims to be syncing', (tester) async {
      final container = _container(queue: queued);
      addTearDown(container.dispose);
      container
          .read(clientUpgradeRequiredProvider.notifier)
          .noteError(clientUpgradeRequiredQueueError);
      await _pump(tester, container, const CloudOutboxSummaryBanner());

      expect(find.text('Syncing cloud work'), findsNothing);
      expect(find.textContaining('being sent'), findsNothing);
      expect(
        find.text('Cloud work is waiting for a newer Icarus'),
        findsOneWidget,
      );
      expect(find.textContaining('2 saved changes are kept on this device'),
          findsOneWidget);
    });

    testWidgets('work that may not be saved here outranks the refusal', (tester) async {
      final container = _container(
        queue: const StrategyOpQueueState(
          accountId: 'account-a',
          durableLoaded: true,
          hasDurabilityFailure: true,
          accountOutbox: twoQueued,
        ),
      );
      addTearDown(container.dispose);
      container
          .read(clientUpgradeRequiredProvider.notifier)
          .noteError(clientUpgradeRequiredQueueError);
      await _pump(tester, container, const CloudOutboxSummaryBanner());

      expect(find.text('Cloud work needs attention'), findsOneWidget);
      expect(
          find.text('Cloud work is waiting for a newer Icarus'), findsNothing);
      expect(find.byKey(const ValueKey('client-upgrade-button')), findsNothing);
    });
  });
}

ProviderContainer _container({
  required StrategyOpQueueState queue,
  LibraryWorkspace workspace = LibraryWorkspace.cloud,
  CloudLibrarySection section = CloudLibrarySection.home,
  bool connected = true,
  bool authReady = true,
  List<ReplayCaptureRecord> captures = const [],
}) {
  return ProviderContainer(overrides: [
    replayCaptureQueueProvider.overrideWith(() => _Captures(captures)),
    authProvider.overrideWith(() => _ReadyAuth(authReady)),
    libraryWorkspaceProvider.overrideWith(() => _Workspace(workspace)),
    cloudLibrarySectionProvider.overrideWith(() => _CloudSection(section)),
    strategyOpQueueProvider.overrideWith(() => _Queue(queue)),
    cloudMediaUploadQueueProvider.overrideWith(_MediaQueue.new),
    convexConnectionProvider.overrideWith((ref) => Stream.value(connected)),
    cloudStrategyNamesProvider.overrideWithValue(const {
      'strategy-needs-review': 'Haven retake',
    }),
    appUpdateStatusProvider.overrideWith(
      (ref) async => const UpdateCheckResult(
        isSupported: true,
        isUpdateAvailable: true,
        source: 'test',
      ),
    ),
    desktopUpdateControllerProvider.overrideWithValue(null),
  ]);
}

Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container,
  Widget banner,
) {
  return tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: ShadApp(home: Scaffold(body: banner)),
    ),
  );
}

ReplayCaptureRecord _capture(
  String accountId, {
  CaptureFailureKind? failure,
}) =>
    ReplayCaptureRecord(
      id: 'capture-$accountId',
      accountId: accountId,
      strategyId: 'replay-$accountId',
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
      failure: failure,
    );

class _Captures extends ReplayCaptureQueue {
  _Captures(this.captures);

  final List<ReplayCaptureRecord> captures;
  final List<String> retried = [];

  @override
  ReplayCaptureQueueState build() =>
      ReplayCaptureQueueState(captures: captures);

  @override
  Future<void> retry(Iterable<String> ids) async => retried.addAll(ids);
}

class _Workspace extends LibraryWorkspaceNotifier {
  _Workspace(this.workspace);

  final LibraryWorkspace workspace;

  @override
  LibraryWorkspace build() => workspace;
}

class _CloudSection extends CloudLibrarySectionNotifier {
  _CloudSection(this.section);

  final CloudLibrarySection section;

  @override
  CloudLibrarySection build() => section;
}

class _ReadyAuth extends AuthProvider {
  _ReadyAuth(this.ready);

  final bool ready;

  @override
  AppAuthState build() => AppAuthState(
        isLoading: false,
        isAuthenticated: true,
        isConvexUserReady: ready,
        convexAuthStatus:
            ready ? ConvexAuthStatus.ready : ConvexAuthStatus.incident,
        user: const User(
          id: 'account-a',
          appMetadata: <String, dynamic>{},
          userMetadata: <String, dynamic>{},
          aud: 'authenticated',
          createdAt: '2026-01-01T00:00:00.000Z',
        ),
      );
}

class _Queue extends StrategyOpQueueNotifier {
  _Queue(this.initialState);

  final StrategyOpQueueState initialState;
  final List<String> discarded = [];

  @override
  StrategyOpQueueState build() => initialState;

  @override
  Future<void> discardDeletedStrategy(String strategyPublicId) async {
    discarded.add(strategyPublicId);
  }
}

class _MediaQueue extends CloudMediaUploadQueueNotifier {
  final List<String> cleared = [];

  @override
  CloudMediaUploadQueueState build() => const CloudMediaUploadQueueState(
        jobs: [],
        isProcessing: false,
      );

  @override
  Future<void> clearJobsForStrategy(String strategyPublicId) async {
    cleared.add(strategyPublicId);
  }
}
