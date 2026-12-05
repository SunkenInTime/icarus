import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/collab/strategy_capabilities.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/strategy_page_source.dart'
    show storeOwnedOpenProvider;
import 'package:icarus/widgets/pages_bar.dart';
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

RemoteEditorSnapshot _snapshot(String? role) => RemoteEditorSnapshot(
      shell: RemoteStrategyShell(
        header: RemoteStrategyHeader(
          publicId: 'strategy-a',
          name: 'Strategy A',
          mapData: 'ascent',
          revision: 3,
          createdAt: _at,
          updatedAt: _at,
          role: role,
        ),
        pages: [_page('page-1', 0), _page('page-2', 1)],
      ),
      activePage: null,
    );

enum _Then { viewer, accessLost, roleUnknown }

class _Remote extends RemoteEditorSnapshotNotifier {
  @override
  Future<RemoteEditorSnapshot?> build() async => _snapshot('editor');

  void change(_Then then) => state = switch (then) {
        _Then.viewer => AsyncData(_snapshot('viewer')),
        _Then.roleUnknown => AsyncData(_snapshot(null)),
        _Then.accessLost => const AsyncError<RemoteEditorSnapshot?>(
            StrategyAccessLost('strategy-a'),
            StackTrace.empty,
          ),
      };
}

class _CloudStrategy extends StrategyProvider {
  @override
  StrategyState build() => const StrategyState(
        strategyId: 'strategy-a',
        strategyName: 'Strategy A',
        source: StrategySource.cloud,
        isOpen: true,
      );
}

class _SlowRefusal extends _CloudStrategy {
  final gate = Completer<void>();

  @override
  Future<PageDeleteAnswer> deletePage(String pageId) async {
    await gate.future;
    return const PageDeleteRefused(EditRefusedViewOnly());
  }
}

class _Session extends StrategyPageSessionNotifier {
  @override
  StrategyPageSessionState build() => const StrategyPageSessionState(
        activePageId: 'page-2',
        availablePageIds: ['page-1', 'page-2'],
        transitionState: PageTransitionState.idle,
        isApplyingPage: false,
      );
}

class _Preferences extends AppPreferencesNotifier {
  @override
  AppPreferences build() =>
      AppPreferences(defaultThemeProfileIdForNewStrategies: 'default');
}

const _words = {
  _Then.viewer:
      "You can only view this strategy now, so that change wasn't made.",
  _Then.accessLost:
      "You no longer have access to this strategy, so that change wasn't made.",
  _Then.roleUnknown: "That change wasn't made. Try again.",
};

class _Editor {
  _Editor({StrategyProvider Function()? strategy})
      : strategy = strategy ?? _CloudStrategy.new;

  final remote = _Remote();
  final StrategyProvider Function() strategy;
  late ProviderContainer container;

  Future<void> pump(WidgetTester tester, Widget body) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        remoteEditorSnapshotProvider.overrideWith(() => remote),
        storeOwnedOpenProvider.overrideWithValue(true),
        durableStrategyOutboxStoreProvider
            .overrideWithValue(MemoryDurableStrategyOutboxStore()),
        strategyOutboxSessionProvider.overrideWithValue(
          const StrategyOutboxSession(
            accountId: null,
            isReady: false,
            hasAuthIncident: false,
          ),
        ),
        strategyProvider.overrideWith(strategy),
        strategyPageSessionProvider.overrideWith(_Session.new),
        appPreferencesProvider.overrideWith(_Preferences.new),
      ],
      child: ToastificationWrapper(
        child: ShadApp(home: Scaffold(body: Center(child: body))),
      ),
    ));
    await tester.pumpAndSettle();
    container = ProviderScope.containerOf(tester.element(find.byWidget(body)));
  }

  Future<void> openPages(WidgetTester tester) async {
    await pump(tester, const PagesBar());
    await tester.tap(find.byIcon(LucideIcons.chevronDown));
    await tester.pumpAndSettle();
  }
}

Future<void> _letToastsClose(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() => toastification.dismissAll(delayForAnimation: false));

  for (final then in _Then.values) {
    testWidgets(
        'deleting a page after the player ${then.name} closes the confirm, '
        'deletes nothing and says why', (tester) async {
      final editor = _Editor();
      await editor.openPages(tester);
      await tester.tap(find.byIcon(LucideIcons.trash200));
      await tester.pumpAndSettle();
      editor.remote.change(then);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('confirm-alert-confirm')), findsNothing);
      expect(find.text(_words[then]!), findsOneWidget);
      expect(find.text('Undo'), findsNothing);
      await _letToastsClose(tester);
    });
  }

  for (final then in [_Then.viewer, _Then.accessLost]) {
    testWidgets(
        'renaming a page after the player ${then.name} closes the dialog, '
        'renames nothing and says why', (tester) async {
      final editor = _Editor();
      await editor.openPages(tester);
      await tester.tap(find.byIcon(LucideIcons.pen200).first);
      await tester.pumpAndSettle();
      editor.remote.change(then);
      await tester.pump();
      await tester.enterText(find.byType(EditableText).last, 'Retake');
      await tester.tap(find.text('Rename').last);
      await tester.pumpAndSettle();

      expect(find.byType(EditableText), findsNothing);
      expect(find.text(_words[then]!), findsOneWidget);
      await _letToastsClose(tester);
    });
  }

  testWidgets(
      'a refusal that lands after the pages bar has gone is still told, '
      'with no error', (tester) async {
    final slow = _SlowRefusal();
    final showBar = ValueNotifier(true);
    final editor = _Editor(strategy: () => slow);
    await editor.pump(
      tester,
      ValueListenableBuilder(
        valueListenable: showBar,
        builder: (_, show, __) =>
            show ? const PagesBar() : const SizedBox.shrink(),
      ),
    );
    await tester.tap(find.byIcon(LucideIcons.chevronDown));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(LucideIcons.trash200));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
    await tester.pump();

    showBar.value = false;
    await tester.pumpAndSettle();
    expect(find.byType(PagesBar), findsNothing);
    slow.gate.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text(_words[_Then.viewer]!), findsOneWidget);
    await _letToastsClose(tester);
  });
}
