import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart'
    show strategyStoppedHereProvider;
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/open_seen.dart';
import 'package:icarus/strategy/strategy_page_models.dart' show StrategySource;
import 'package:icarus/strategy/strategy_page_source.dart'
    show storeOwnedOpenProvider;
import 'package:icarus/widgets/dialogs/deleted_page_dialog.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

const DeletedPage _page = (pageId: 'page-1', name: 'A exec');

class _RefusedSession extends StrategyPageSessionNotifier {
  _RefusedSession(this.answer);

  final RestoreResult answer;
  int restores = 0;

  @override
  StrategyPageSessionState build() => const StrategyPageSessionState(
        activePageId: 'page-1',
        availablePageIds: ['page-2'],
        transitionState: PageTransitionState.idle,
        isApplyingPage: false,
        deletedPage: _page,
      );

  @override
  Future<RestoreResult> restoreDeletedPage() async {
    restores += 1;
    return answer;
  }
}

class _OpenStrategy extends StrategyProvider {
  int closes = 0;

  @override
  StrategyState build() => const StrategyState(
        strategyId: 'stopped',
        strategyName: 'Stopped',
        source: StrategySource.cloud,
        isOpen: true,
      );

  @override
  CloseChange closeStrategy({required OpenSeen asked}) {
    closes += 1;
    return Changed(asked);
  }
}

void main() {
  testWidgets(
      'when the strategy stops syncing while the dialog is open, it offers only '
      'the way back to the library', (tester) async {
    final stopped = StateProvider<bool>((ref) => false);
    final strategies = _OpenStrategy();
    late WidgetRef ref;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        strategyPageSessionProvider
            .overrideWith(() => _RefusedSession(const RestoreFailed())),
        storeOwnedOpenProvider.overrideWithValue(false),
        strategyProvider.overrideWith(() => strategies),
        strategyStoppedHereProvider.overrideWith((ref) => ref.watch(stopped)),
      ],
      child: ShadApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Consumer(builder: (context, widgetRef, _) {
          ref = widgetRef;
          return const Text('library');
        }),
      ),
    ));
    final library = tester.element(find.text('library'));
    unawaited(Navigator.of(library).push(
      MaterialPageRoute<void>(builder: (_) => const Text('editor')),
    ));
    await tester.pumpAndSettle();
    unawaited(DeletedPageDialog.show(
      tester.element(find.text('editor')),
      _page,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Back to library'), findsNothing);

    ref.read(stopped.notifier).state = true;
    await tester.pumpAndSettle();
    expect(find.text('Restore page'), findsNothing);
    expect(find.text('Discard changes'), findsNothing);
    expect(find.textContaining('If you leave, you lose them'), findsOneWidget);
    await tester.tap(find.text('Back to library'));
    await tester.pumpAndSettle();
    expect(strategies.closes, 1);
    expect(find.text('editor'), findsNothing);
    expect(find.text('library'), findsOneWidget);
  });

  for (final (answer, words) in [
    (
      const RestoreViewOnly(),
      "You can only view this strategy now, so the page wasn't restored.",
    ),
    (
      const RestoreAccessLost(),
      "You no longer have access to this strategy, so the page wasn't "
          'restored.',
    ),
  ]) {
    testWidgets(
        'a restore refused with ${answer.runtimeType} says why in the dialog, '
        'which stays open', (tester) async {
      final session = _RefusedSession(answer);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          strategyPageSessionProvider.overrideWith(() => session),
          storeOwnedOpenProvider.overrideWithValue(false),
        ],
        child: ShadApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ShadButton(
                  onPressed: () => DeletedPageDialog.show(context, _page),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Restore page'));
      await tester.pumpAndSettle();

      expect(session.restores, 1);
      expect(find.text(words), findsOneWidget);
      expect(find.byType(DeletedPageDialog), findsOneWidget);
    });
  }
}
