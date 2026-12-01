import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/update_checker.dart';
import 'package:icarus/library_store/cloud_sender_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/remote_library_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/desktop_update_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/update_status_provider.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/store_sync_face.dart';
import 'package:icarus/widgets/cloud_outbox_summary_banner.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _longName = 'B split retake against a stacked site v2';
const _refused = "Icarus couldn't take the latest update from the server";
const _stopped = 'Sync stopped · restart Icarus to resume';

final List<StoreStrategyWork> _work = [
  (
    strategyId: 'held',
    name: _longName,
    ahead: StoreNeedsUser(0, const {HeldFor.resultRefused: 0}),
  ),
  (
    strategyId: 'sending',
    name: 'B split retake against a stacked site v3',
    ahead: const StoreSending(2),
  ),
];

RenderParagraph _paragraphOf(WidgetTester tester, String text) =>
    tester.renderObject<RenderParagraph>(find.textContaining(text).last);

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  SenderRun run = const SenderRunning(),
  StoreSyncFacts? facts,
  List<StoreStrategyWork>? work,
}) async {
  final container = ProviderContainer(overrides: [
    if (facts != null) storeSyncFactsProvider.overrideWithValue(facts),
    authProvider.overrideWith(_ReadyAuth.new),
    libraryWorkspaceProvider.overrideWith(_Workspace.new),
    cloudLibrarySectionProvider.overrideWith(_Home.new),
    strategyOpQueueProvider.overrideWith(_Queue.new),
    cloudMediaUploadQueueProvider.overrideWith(_MediaQueue.new),
    convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
    cloudStrategyNamesProvider.overrideWithValue(const {}),
    storeAccountWorkProvider.overrideWith(() => _StoreWork(work ?? _work)),
    senderRunProvider.overrideWith(() => _Runs(run)),
    appUpdateStatusProvider.overrideWith(
      (ref) async => const UpdateCheckResult(
        isSupported: true,
        isUpdateAvailable: false,
        source: 'test',
      ),
    ),
    desktopUpdateControllerProvider.overrideWithValue(null),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const ShadApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: CloudOutboxSummaryBanner(),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return container;
}

void main() {
  testWidgets(
      'a held row shows its whole reason while its long name is shortened',
      (tester) async {
    await _pump(tester);

    expect(find.textContaining(_refused), findsOneWidget);
    expect(_paragraphOf(tester, _refused).didExceedMaxLines, isFalse);
  });

  testWidgets(
      'a shortened name keeps the whole name in a tooltip, so v2 and v3 '
      'stay told apart', (tester) async {
    await _pump(tester, run: const SenderStopped('threw twice'));

    expect(
      find.byWidgetPredicate(
        (widget) => widget is Tooltip && widget.message == _longName,
      ),
      findsOneWidget,
    );
  });

  testWidgets(
      'when sending has stopped, every store row says so with the chip\'s '
      'words', (tester) async {
    await _pump(tester, run: const SenderStopped('threw twice'));

    expect(find.text(_stopped), findsNWidgets(2));
    expect(find.textContaining(_refused), findsNothing);
  });

  testWidgets(
      'when sending has stopped, the detail line names the strategies and '
      'claims nothing needs review', (tester) async {
    await _pump(tester, run: const SenderStopped('threw twice'));

    expect(find.text('2 strategies need attention.'), findsOneWidget);
    expect(find.textContaining('review'), findsNothing);
  });

  testWidgets('the rows keep their width when they start to scroll',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    List<StoreStrategyWork> rows(int count) => [
          for (var n = 1; n <= count; n++)
            (
              strategyId: 'v$n',
              name: 'Retake v$n',
              ahead: StoreNeedsUser(0, const {HeldFor.resultRefused: 0}),
            ),
        ];
    double rowWidth() => tester
        .getSize(find
            .ancestor(
              of: find.text('Retake v1'),
              matching: find.byType(ShadButton),
            )
            .first)
        .width;

    await _pump(tester, work: rows(1));
    final fits = rowWidth();
    await _pump(tester, work: rows(8));

    expect(rowWidth(), fits);
    await tester.pumpAndSettle();
  });

  group('the stopped words on the rows follow the chip', _rowsFollowTheChip);

  group('the card\'s detail line', () {
    StoreStrategyWork held(String id, int ops) => (
          strategyId: id,
          name: 'Retake $id',
          ahead: StoreNeedsUser(ops, {HeldFor.resultRefused: ops}),
        );

    testWidgets('names only strategies when no saved change is counted',
        (tester) async {
      await _pump(tester, work: [held('a', 0)]);

      expect(find.text('1 strategy needs attention.'), findsOneWidget);
      expect(find.textContaining('saved change'), findsNothing);
    });

    testWidgets('counts the saved changes held', (tester) async {
      await _pump(tester, work: [held('a', 3)]);

      expect(
        find.text('3 saved changes need review across 1 strategy.'),
        findsOneWidget,
      );
    });

    testWidgets(
        'with some strategies holding changes and others not, counts the real '
        'changes across every strategy', (tester) async {
      await _pump(tester, work: [held('a', 0), held('b', 3), held('c', 0)]);

      expect(
        find.text('3 saved changes need review across 3 strategies.'),
        findsOneWidget,
      );
    });
  });

  testWidgets(
      'eight rows stay inside half the window and scroll with the scrollbar '
      'showing', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(tester, work: [
      for (var n = 1; n <= 8; n++)
        (
          strategyId: 'v$n',
          name: 'B split retake against a stacked site v$n',
          ahead: StoreNeedsUser(0, const {HeldFor.resultRefused: 0}),
        ),
    ]);

    expect(
      tester.getSize(find.byKey(const ValueKey('cloud-outbox-summary'))).height,
      lessThanOrEqualTo(360),
    );
    final scrollbar = tester.widget<RawScrollbar>(find.byType(RawScrollbar));
    expect(scrollbar.thumbVisibility, isTrue);
    expect(
      tester
          .state<ScrollableState>(find.byType(Scrollable).last)
          .position
          .maxScrollExtent,
      greaterThan(0),
    );
  });
}

final _stoppedFacts = <(String, StoreSyncFacts, bool)>[
  ('sending has stopped', const StoreSyncFacts(sendingStopped: true), true),
  (
    'sending has stopped while the canvas holds work the store has not '
        'taken yet',
    const StoreSyncFacts(sendingStopped: true, canvasAheadOfStore: true),
    false,
  ),
  (
    'sending has stopped while the player is typing in a text',
    const StoreSyncFacts(sendingStopped: true, typing: true),
    false,
  ),
  (
    'sending has stopped before the queues have loaded',
    const StoreSyncFacts(sendingStopped: true, queuesLoaded: false),
    false,
  ),
  (
    'sending has stopped and saving has stopped too',
    const StoreSyncFacts(sendingStopped: true, storeStopped: true),
    false,
  ),
  (
    'sending has stopped and a write was never confirmed',
    const StoreSyncFacts(sendingStopped: true, writeUnconfirmed: true),
    false,
  ),
  (
    'sending has stopped and saved work cannot be read',
    const StoreSyncFacts(sendingStopped: true, workUnreadable: true),
    false,
  ),
  (
    'sending has stopped and a page brought back cannot be counted',
    const StoreSyncFacts(sendingStopped: true, pageBack: null),
    false,
  ),
  ('sending is running', const StoreSyncFacts(), false),
];

void _rowsFollowTheChip() {
  for (final (name, facts, says) in _stoppedFacts) {
    testWidgets('$name: the rows say sending stopped only where the chip would',
        (tester) async {
      await _pump(tester, facts: facts);

      expect(storeSyncFaceOf(facts) is SendingStopped, says);
      expect(find.text(_stopped), says ? findsNWidgets(2) : findsNothing);
    });
  }
}

class _StoreWork extends StoreAccountWork {
  _StoreWork(this.work);

  final List<StoreStrategyWork> work;

  @override
  List<StoreStrategyWork> build() => work;
}

class _Runs extends SenderRuns {
  _Runs(this.run);

  final SenderRun run;

  @override
  SenderRun build() => run;
}

class _Workspace extends LibraryWorkspaceNotifier {
  @override
  LibraryWorkspace build() => LibraryWorkspace.cloud;
}

class _Home extends CloudLibrarySectionNotifier {
  @override
  CloudLibrarySection build() => CloudLibrarySection.home;
}

class _ReadyAuth extends AuthProvider {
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

class _Queue extends StrategyOpQueueNotifier {
  @override
  StrategyOpQueueState build() => const StrategyOpQueueState(
        accountId: 'account-a',
        durableLoaded: true,
      );
}

class _MediaQueue extends CloudMediaUploadQueueNotifier {
  @override
  CloudMediaUploadQueueState build() => const CloudMediaUploadQueueState(
        jobs: [],
        isProcessing: false,
      );
}
