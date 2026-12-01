import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/generated/convex_error_codes.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/in_app_debug_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/strategy_page_source.dart'
    show StoreOwned, StoreOwnership, storeOwnedProvider;
import 'package:icarus/widgets/dialogs/strategy/rename_strategy_dialog.dart';
import 'package:icarus_library/icarus_library.dart'
    show
        Account,
        LibraryStore,
        MemoryEngine,
        MemoryStorage,
        StoreNotOpened,
        StoreOpened;
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';

const _id = 'strategy-a';
final _at = DateTime.utc(2026, 12, 1);

const _cannotRename = "You can't rename this strategy.";
const _notRenamed = "The strategy wasn't renamed. Try again.";
const _roleUnknown = "That change wasn't made. Try again.";
const _viewOnly =
    "You can only view this strategy now, so that change wasn't made.";

RemoteStrategyShell _shell(String role) => RemoteStrategyShell(
      header: RemoteStrategyHeader(
        publicId: _id,
        name: 'Strategy A',
        mapData: 'ascent',
        revision: 3,
        createdAt: _at,
        updatedAt: _at,
        role: role,
      ),
      pages: const [],
    );

class _Server extends Fake implements ConvexStrategyRepository {
  _Server({this.answer});

  final Future<void> Function()? answer;
  final renames = <String>[];

  @override
  Future<RemoteStrategyShell> fetchShell(
    String strategyPublicId, {
    String? shareToken,
  }) async =>
      _shell('editor');

  @override
  Future<void> updateStrategyName({
    required String strategyPublicId,
    required String name,
    required int expectedRevision,
  }) async {
    renames.add(name);
    await answer?.call();
  }
}

class _InLibrary extends StrategyProvider {
  @override
  StrategyState build() => const StrategyState(
        strategyId: null,
        strategyName: null,
        source: null,
        isOpen: false,
      );
}

class _OpenInCloud extends StrategyProvider {
  @override
  StrategyState build() => const StrategyState(
        strategyId: _id,
        strategyName: 'Strategy A',
        source: StrategySource.cloud,
        isOpen: true,
      );
}

class _ShellNeverArrives extends RemoteEditorSnapshotNotifier {
  @override
  Future<RemoteEditorSnapshot?> build() =>
      Completer<RemoteEditorSnapshot?>().future;
}

class _ViewerShell extends RemoteEditorSnapshotNotifier {
  @override
  Future<RemoteEditorSnapshot?> build() async =>
      RemoteEditorSnapshot(shell: _shell('viewer'), activePage: null);
}

class _NotOwned extends StoreOwnership {
  @override
  StoreOwned? build() => null;
}

class _Owned extends StoreOwnership {
  _Owned(this.store);

  final LibraryStore store;

  @override
  StoreOwned? build() => StoreOwned(_id, store, Account('account-a'));
}

Future<LibraryStore> _emptyStore(WidgetTester tester) async =>
    (await tester.runAsync(() async {
      final opened = await LibraryStore.open(
        MemoryEngine(MemoryStorage()),
        canRead: appCanRead,
        build: 'test-build',
      );
      return switch (opened) {
        StoreOpened(:final store) => store,
        StoreNotOpened(:final problem) => throw StateError('$problem'),
      };
    }))!;

Future<void> _openDialog(
  WidgetTester tester, {
  required List<Override> overrides,
}) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [
      cloudLibraryShowsCopyProvider.overrideWithValue(false),
      ...overrides,
    ],
    child: ToastificationWrapper(
      child: ShadApp(
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => ShadButton(
                onPressed: () => showShadDialog<void>(
                  context: context,
                  builder: (_) => const RenameStrategyDialog(
                    strategyId: _id,
                    currentName: 'Strategy A',
                    source: StrategySource.cloud,
                  ),
                ),
                child: const Text('Open rename'),
              ),
            ),
          ),
        ),
      ),
    ),
  ));
  await tester.pump();
  await tester.tap(find.text('Open rename'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(EditableText), 'Retake');
}

Future<void> _pressRename(WidgetTester tester) async {
  await tester.tap(find.text('Rename'));
  await tester.pumpAndSettle();
}

Future<void> _letToastsClose(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pump(const Duration(seconds: 1));
}

bool _dialogOpen() => find.byType(RenameStrategyDialog).evaluate().isNotEmpty;

String _typedName(WidgetTester tester) =>
    tester.widget<EditableText>(find.byType(EditableText)).controller.text;

Iterable<DebugLogEntry> _renameWarnings() => appProviderContainer
    .read(inAppDebugProvider)
    .where((entry) => entry.source == 'rename_strategy_dialog.rename');

void main() {
  setUpAll(() => appProviderContainer = ProviderContainer());
  setUp(
      () => appProviderContainer.read(inAppDebugProvider.notifier).clearLogs());
  tearDown(() => toastification.dismissAll(delayForAnimation: false));

  testWidgets(
      'a rename the server refuses closes the dialog and says it cannot be '
      'renamed', (tester) async {
    await _openDialog(tester, overrides: [
      strategyProvider.overrideWith(_InLibrary.new),
      convexStrategyRepositoryProvider.overrideWithValue(_Server(
        answer: () async => throw const ConvexFunctionException(
          code: ConvexErrorCode.forbidden,
          rawCode: 'FORBIDDEN',
          message: 'You cannot edit this strategy.',
        ),
      )),
    ]);
    await _pressRename(tester);

    expect(_dialogOpen(), isFalse);
    expect(find.text(_cannotRename), findsOneWidget);
    expect(_renameWarnings(), hasLength(1));
    await _letToastsClose(tester);
  });

  testWidgets(
      'a rename of a strategy the owner deleted closes the dialog and says it '
      'cannot be renamed', (tester) async {
    await _openDialog(tester, overrides: [
      strategyProvider.overrideWith(_InLibrary.new),
      convexStrategyRepositoryProvider.overrideWithValue(_Server(
        answer: () async => throw const ConvexFunctionException(
          code: ConvexErrorCode.notFound,
          rawCode: 'NOT_FOUND',
          message: 'Strategy not found: strategy-a',
        ),
      )),
    ]);
    await _pressRename(tester);

    expect(_dialogOpen(), isFalse);
    expect(find.text(_cannotRename), findsOneWidget);
    expect(_renameWarnings(), hasLength(1));
    await _letToastsClose(tester);
  });

  testWidgets(
      'a rename that fails for any other reason keeps the dialog and the typed '
      'name, and says to try again', (tester) async {
    await _openDialog(tester, overrides: [
      strategyProvider.overrideWith(_InLibrary.new),
      convexStrategyRepositoryProvider.overrideWithValue(_Server(
        answer: () async => throw StateError('the connection dropped'),
      )),
    ]);
    await _pressRename(tester);

    expect(_dialogOpen(), isTrue);
    expect(_typedName(tester), 'Retake');
    expect(find.text(_notRenamed), findsOneWidget);
    expect(_renameWarnings(), hasLength(1));
    await _letToastsClose(tester);
  });

  testWidgets(
      'a rename of the open strategy whose details have not arrived keeps the '
      'dialog and the typed name, and says to try again', (tester) async {
    final server = _Server();
    await _openDialog(tester, overrides: [
      strategyProvider.overrideWith(_OpenInCloud.new),
      remoteEditorSnapshotProvider.overrideWith(_ShellNeverArrives.new),
      storeOwnedProvider.overrideWith(_NotOwned.new),
      convexStrategyRepositoryProvider.overrideWithValue(server),
    ]);
    await _pressRename(tester);

    expect(server.renames, isEmpty);
    expect(_dialogOpen(), isTrue);
    expect(_typedName(tester), 'Retake');
    expect(find.text(_notRenamed), findsOneWidget);
    await _letToastsClose(tester);
  });

  testWidgets(
      'a rename the library store refuses because the player can only view '
      'closes the dialog and says why', (tester) async {
    final store = await _emptyStore(tester);
    await _openDialog(tester, overrides: [
      strategyProvider.overrideWith(_OpenInCloud.new),
      remoteEditorSnapshotProvider.overrideWith(_ViewerShell.new),
      storeOwnedProvider.overrideWith(() => _Owned(store)),
    ]);
    ProviderScope.containerOf(tester.element(find.byType(EditableText)))
        .listen(remoteEditorSnapshotProvider, (_, __) {});
    await tester.pump();
    await _pressRename(tester);

    expect(_dialogOpen(), isFalse);
    expect(find.text(_viewOnly), findsOneWidget);
    await _letToastsClose(tester);
  });

  testWidgets(
      'a rename the library store refuses before the role is known keeps the '
      'dialog and the typed name, and says the change was not made',
      (tester) async {
    final store = await _emptyStore(tester);
    await _openDialog(tester, overrides: [
      strategyProvider.overrideWith(_OpenInCloud.new),
      remoteEditorSnapshotProvider.overrideWith(_ShellNeverArrives.new),
      storeOwnedProvider.overrideWith(() => _Owned(store)),
    ]);
    await _pressRename(tester);

    expect(_dialogOpen(), isTrue);
    expect(_typedName(tester), 'Retake');
    expect(find.text(_roleUnknown), findsOneWidget);
    await _letToastsClose(tester);
  });

  testWidgets(
      'pressing Rename twice while the first is on its way renames once',
      (tester) async {
    final answer = Completer<void>();
    final server = _Server(answer: () => answer.future);
    await _openDialog(tester, overrides: [
      strategyProvider.overrideWith(_InLibrary.new),
      convexStrategyRepositoryProvider.overrideWithValue(server),
    ]);
    await tester.tap(find.text('Rename'));
    await tester.pump();
    await tester.tap(find.text('Rename'), warnIfMissed: false);
    await tester.pump();
    await tester.showKeyboard(find.byType(EditableText));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    answer.complete();
    await tester.pumpAndSettle();

    expect(server.renames, ['Retake']);
    expect(_dialogOpen(), isFalse);
  });
}
