import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/widgets/pages_bar.dart';
import 'package:icarus/widgets/touch/pages.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';

final _at = DateTime.utc(2026, 9, 29);

RemotePage _page(String id, int sortIndex) => RemotePage(
      publicId: id,
      strategyPublicId: 'strategy-a',
      name: 'Page ${sortIndex + 1}',
      sortIndex: sortIndex,
      isAttack: true,
      revision: 1,
      createdAt: _at,
      updatedAt: _at,
    );

RemoteEditorSnapshot _snapshot(List<RemotePage> pages) => RemoteEditorSnapshot(
      shell: RemoteStrategyShell(
        header: RemoteStrategyHeader(
          publicId: 'strategy-a',
          name: 'Strategy A',
          mapData: 'ascent',
          revision: 3,
          createdAt: _at,
          updatedAt: _at,
        ),
        pages: pages,
      ),
      activePage: null,
    );

/// The server's pages. A refresh waits on [refreshGate] and then lists
/// [afterRefresh].
class _Remote extends RemoteEditorSnapshotNotifier {
  Completer<void>? refreshGate;
  List<RemotePage> pages = [_page('page-1', 0), _page('page-2', 1)];
  List<RemotePage> afterRefresh = [_page('page-1', 0), _page('page-2', 1)];

  @override
  Future<RemoteEditorSnapshot?> build() async => _snapshot(pages);

  @override
  Future<void> refresh() async {
    await refreshGate?.future;
    state = AsyncData(_snapshot(afterRefresh));
  }
}

/// A cloud strategy whose deletes the server accepts, after [deleteGate].
class _CloudStrategy extends StrategyProvider {
  final List<String> deleted = [];
  final List<String> renamed = [];
  final List<String> selected = [];
  final List<(int, int)> reordered = [];
  Completer<void>? deleteGate;

  @override
  StrategyState build() => const StrategyState(
        strategyId: 'strategy-a',
        strategyName: 'Strategy A',
        source: StrategySource.cloud,
        isOpen: true,
      );

  @override
  Future<PageDeleteAnswer> deletePage(String pageId) async {
    deleted.add(pageId);
    await deleteGate?.future;
    return const PageDeleted();
  }

  @override
  Future<EditGate> renamePage(String pageId, String newName) async {
    renamed.add('$pageId: $newName');
    return const EditAllowed();
  }

  @override
  Future<void> selectPage(String pageId) async => selected.add(pageId);

  @override
  Future<void> reorderPage(int oldIndex, int newIndex) async =>
      reordered.add((oldIndex, newIndex));

  void switchTo(String strategyId) =>
      state = state.copyWith(strategyId: strategyId);
}

class _Session extends StrategyPageSessionNotifier {
  final List<String> restored = [];
  final List<String> opened = [];
  bool openFails = false;

  /// A restore waits on this, then answers [restoreOutcome].
  Completer<void>? restoreGate;
  DeletedPageRestore restoreOutcome = DeletedPageRestore.restored;

  /// Runs while a page is opening, before it fails or lands.
  void Function()? duringOpen;

  @override
  StrategyPageSessionState build() => const StrategyPageSessionState(
        activePageId: 'page-2',
        availablePageIds: ['page-1', 'page-2'],
        transitionState: PageTransitionState.idle,
        isApplyingPage: false,
      );

  @override
  Future<DeletedPageRestore> restorePageFromTrash(String pageId) async {
    restored.add(pageId);
    await restoreGate?.future;
    return restoreOutcome;
  }

  @override
  Future<void> setActivePageAnimated(
    String pageId, {
    required PageTransitionDirection direction,
    Duration duration = Duration.zero,
  }) async {
    duringOpen?.call();
    if (openFails) throw StateError('Could not load the page.');
    opened.add(pageId);
  }
}

class _Preferences extends AppPreferencesNotifier {
  @override
  AppPreferences build() =>
      AppPreferences(defaultThemeProfileIdForNewStrategies: 'default');
}

const _caps = StrategyCapabilities(
  canRenameStrategy: false,
  canDeleteStrategy: false,
  canDuplicateStrategy: false,
  canMoveStrategy: false,
  canEditPages: true,
  canAddPage: true,
  canRenamePage: true,
  canDeletePage: true,
  canReorderPages: true,
  canCreateFolder: false,
  canEditFolder: false,
  canDeleteFolder: false,
  canMoveFolder: false,
);

class _Harness {
  final strategy = _CloudStrategy();
  final session = _Session();
  final remote = _Remote();
  final showBar = ValueNotifier(true);
  StrategyCapabilities caps = _caps;

  Future<void> pump(
    WidgetTester tester, {
    Widget bar = const PagesBar(),
  }) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        remoteEditorSnapshotProvider.overrideWith(() => remote),
        // The bar draws the outbox's waiting page changes; none wait here.
        durableStrategyOutboxStoreProvider
            .overrideWithValue(MemoryDurableStrategyOutboxStore()),
        strategyOutboxSessionProvider.overrideWithValue(
          const StrategyOutboxSession(
            accountId: null,
            isReady: false,
            hasAuthIncident: false,
          ),
        ),
        strategyProvider.overrideWith(() => strategy),
        strategyPageSessionProvider.overrideWith(() => session),
        appPreferencesProvider.overrideWith(_Preferences.new),
        currentStrategyCapabilitiesProvider.overrideWithValue(caps),
      ],
      child: ToastificationWrapper(
        child: ShadApp(
          home: Scaffold(
            body: Center(
              child: ValueListenableBuilder(
                valueListenable: showBar,
                builder: (_, show, __) =>
                    show ? bar : const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    if (bar is! PagesBar) return;
    await tester.tap(find.byIcon(LucideIcons.chevronDown));
    await tester.pumpAndSettle();
  }

  Future<void> rightClick(WidgetTester tester, String text) async {
    await tester.tapAt(
      tester.getCenter(find.text(text).last),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
  }

  /// Opens Page 2's delete confirmation (the page you are on) and confirms.
  Future<void> confirmDelete(WidgetTester tester) async {
    await tester.tap(find.byIcon(LucideIcons.trash200));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
  }
}

Future<_Harness> _deleted(WidgetTester tester) async {
  final harness = _Harness();
  await harness.pump(tester);
  await harness.confirmDelete(tester);
  await tester.pumpAndSettle();
  expect(harness.strategy.deleted, ['page-2']);
  expect(find.text("Deleted 'Page 2'"), findsOneWidget);
  return harness;
}

/// Result toasts close on a timer, which must not outlive the test.
Future<void> _letToastsClose(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() => toastification.dismissAll(delayForAnimation: false));

  testWidgets('Undo after a cloud delete restores the page and goes back to it',
      (tester) async {
    final harness = await _deleted(tester);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(harness.session.restored, ['page-2']);
    expect(harness.session.opened, ['page-2']);
    expect(find.text('Undo'), findsNothing);
  });

  testWidgets('a second tap on Undo restores nothing more', (tester) async {
    final harness = await _deleted(tester);

    await tester.tap(find.text('Undo'));
    await tester.tap(find.text('Undo'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(harness.session.restored, ['page-2']);
  });

  testWidgets('leaving the strategy takes the Undo offer away', (tester) async {
    final harness = await _deleted(tester);

    harness.showBar.value = false;
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
    expect(harness.session.restored, isEmpty);
  });

  testWidgets('Undo does nothing once another strategy is open',
      (tester) async {
    final harness = await _deleted(tester);

    harness.strategy.switchTo('strategy-b');
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(harness.session.restored, isEmpty);
  });

  testWidgets('switching strategies while the delete lands offers no Undo',
      (tester) async {
    final harness = _Harness();
    harness.strategy.deleteGate = Completer();
    await harness.pump(tester);
    await harness.confirmDelete(tester);
    await tester.pump();

    harness.strategy.switchTo('strategy-b');
    harness.strategy.deleteGate!.complete();
    await tester.pumpAndSettle();
    expect(harness.strategy.deleted, ['page-2']);
    expect(find.text('Undo'), findsNothing);
  });

  testWidgets('leaving while Undo is refreshing the list is safe',
      (tester) async {
    final harness = await _deleted(tester);
    harness.remote.refreshGate = Completer();

    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(harness.session.restored, ['page-2']);
    harness.showBar.value = false;
    await tester.pumpAndSettle();
    harness.remote.refreshGate!.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(harness.session.opened, isEmpty);
  });

  testWidgets('a restore the list does not show yet says only that',
      (tester) async {
    final harness = await _deleted(tester);
    harness.remote.afterRefresh = [_page('page-1', 0)];

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text("Restored 'Page 2'."), findsOneWidget);
    expect(harness.session.opened, isEmpty);
    await _letToastsClose(tester);
  });

  testWidgets('a restored page that will not open says so', (tester) async {
    final harness = await _deleted(tester);
    harness.session.openFails = true;

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(
      find.text("Restored 'Page 2', but could not open it. It is in the "
          'pages list.'),
      findsOneWidget,
    );
    await _letToastsClose(tester);
  });

  testWidgets('switching strategies with the confirmation open deletes nothing',
      (tester) async {
    final harness = _Harness();
    await harness.pump(tester);
    await tester.tap(find.byIcon(LucideIcons.trash200));
    await tester.pumpAndSettle();

    harness.strategy.switchTo('strategy-b');
    await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
    await tester.pumpAndSettle();
    expect(harness.strategy.deleted, isEmpty);
    expect(find.text('Undo'), findsNothing);
  });

  testWidgets('a page deleted again while opening is not claimed as listed',
      (tester) async {
    final harness = await _deleted(tester);
    harness.session
      ..openFails = true
      ..duringOpen = () =>
          harness.remote.state = AsyncData(_snapshot([_page('page-1', 0)]));

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(
        find.text("Restored 'Page 2', but could not open it."), findsOneWidget);
    await _letToastsClose(tester);
  });

  testWidgets('a failed restore after leaving names the strategy it was in',
      (tester) async {
    final harness = await _deleted(tester);
    harness.session
      ..restoreGate = Completer()
      ..restoreOutcome = DeletedPageRestore.failed;

    await tester.tap(find.text('Undo'));
    await tester.pump();
    harness.strategy.switchTo('strategy-b');
    harness.session.restoreGate!.complete();
    await tester.pumpAndSettle();
    expect(
      find.text("Could not confirm that 'Page 2' was restored in Strategy A. "
          "Once you're connected, check the pages list or that strategy's "
          'Recently deleted.'),
      findsOneWidget,
    );
    await _letToastsClose(tester);
  });

  group('the touch Pages tab', () {
    const tab = SizedBox(width: 234, height: 114, child: TouchPages());

    Future<void> swipe(WidgetTester tester, Finder from, Offset by) async {
      final finger = await tester.startGesture(tester.getCenter(from));
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(by / 10);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 300));
      await finger.up();
      await tester.pumpAndSettle();
    }

    testWidgets('a swipe over a page scrolls; only its grip moves it',
        (tester) async {
      final harness = _Harness()
        ..remote.pages = [for (var i = 0; i < 6; i++) _page('page-${i + 1}', i)];
      await harness.pump(
        tester,
        bar: const SizedBox(width: 234, height: 232, child: TouchPages()),
      );
      final page1 = find.byKey(const ValueKey('touch-page-page-1'));
      final top = tester.getTopLeft(page1).dy;

      await swipe(tester, page1, const Offset(0, -40));
      expect(harness.strategy.selected, isEmpty);
      expect(harness.strategy.reordered, isEmpty);
      expect(
        page1.evaluate().isEmpty || tester.getTopLeft(page1).dy < top,
        isTrue,
      );

      await swipe(
        tester,
        find.byKey(const ValueKey('touch-page-grip-page-2')),
        const Offset(0, 50),
      );
      expect(harness.strategy.reordered, [(1, 2)]);
    });

    testWidgets('Delete asks first, then offers Undo', (tester) async {
      final harness = _Harness();
      await harness.pump(tester, bar: tab);

      await tester
          .tap(find.byKey(const ValueKey('touch-page-more-page-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(harness.strategy.deleted, isEmpty);

      await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
      await tester.pumpAndSettle();
      expect(harness.strategy.deleted, ['page-1']);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(harness.session.restored, ['page-1']);
    });

    testWidgets('sideways, the name being typed shows above the keyboard',
        (tester) async {
      tester.view.physicalSize = const Size(750, 340);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final harness = _Harness();
      await harness.pump(tester, bar: tab);

      await tester
          .tap(find.byKey(const ValueKey('touch-page-more-page-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 180);
      await tester.pumpAndSettle();
      expect(find.byType(EditableText).hitTestable(), findsOneWidget);

      await tester.enterText(find.byType(EditableText), 'Lurk');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(harness.strategy.renamed, ['page-1: Lurk']);
    });
  });

  group('right-clicking a page', () {
    testWidgets('Delete asks first, then offers Undo like the button',
        (tester) async {
      final harness = _Harness();
      await harness.pump(tester);

      await harness.rightClick(tester, 'Page 1');
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(harness.strategy.deleted, isEmpty);
      expect(find.text("Delete 'Page 1'?"), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
      await tester.pumpAndSettle();
      expect(harness.strategy.deleted, ['page-1']);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(harness.session.restored, ['page-1']);
    });

    testWidgets('Rename opens the rename dialog for that page', (tester) async {
      final harness = _Harness();
      await harness.pump(tester);

      await harness.rightClick(tester, 'Page 1');
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), 'Mid control');
      await tester.tap(find.widgetWithText(ShadButton, 'Rename'));
      await tester.pumpAndSettle();
      expect(harness.strategy.renamed, ['page-1: Mid control']);
    });

    testWidgets('the last page cannot be deleted', (tester) async {
      final harness = _Harness();
      harness.remote.pages = [_page('page-2', 0)];
      await harness.pump(tester);

      await harness.rightClick(tester, 'Page 1');
      final delete = tester.widget<ShadContextMenuItem>(
        find.ancestor(
          of: find.text('Delete'),
          matching: find.byType(ShadContextMenuItem),
        ),
      );
      expect(delete.enabled, isFalse);
      await tester.tap(find.text('Delete'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text("Delete 'Page 1'?"), findsNothing);
      expect(harness.strategy.deleted, isEmpty);
    });

    testWidgets('a viewer gets no menu', (tester) async {
      final harness = _Harness()
        ..caps = StrategyCapabilities.fromCloudRole('viewer');
      await harness.pump(tester);

      await harness.rightClick(tester, 'Page 1');
      expect(find.text('Rename'), findsNothing);
      expect(find.text('Delete'), findsNothing);
    });
  });

  testWidgets('a page that can no longer come back says so', (tester) async {
    final harness = await _deleted(tester);
    harness.session.restoreOutcome = DeletedPageRestore.gone;

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text("'Page 2' can no longer be restored."), findsOneWidget);
    await _letToastsClose(tester);
  });

  test('Undo failure messages', () {
    expect(
      undoFailedMessage(lookupAppLocalizations(const Locale('en')), 'Page 2',
          DeletedPageRestore.failed,
          strategyName: null),
      "Could not confirm that 'Page 2' was restored. Once you're connected, "
      'check the pages list or Recently deleted.',
    );
    expect(
      undoFailedMessage(lookupAppLocalizations(const Locale('en')), 'Page 2',
          DeletedPageRestore.failed,
          strategyName: ''),
      "Could not confirm that 'Page 2' was restored. Once you're connected, "
      "check the pages list or its strategy's Recently deleted.",
    );
    expect(
      undoFailedMessage(lookupAppLocalizations(const Locale('en')), 'Page 2',
          DeletedPageRestore.gone,
          strategyName: 'Strategy A'),
      "'Page 2' can no longer be restored.",
    );
  });
}
