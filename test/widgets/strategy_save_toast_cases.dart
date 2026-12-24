import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/active_page_live_sync_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/widgets/global_shortcuts.dart';
import 'package:icarus/widgets/strategy_save_icon_button.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:toastification/toastification.dart';

/// The save toast after the press: it must say where the work actually is,
/// read from the library and the outboxes, not from the press.
void main() {
  setUpAll(() {
    appProviderContainer = ProviderContainer();
  });

  tearDownAll(() => appProviderContainer.dispose());

  testWidgets(
      'a store-owned canvas the store has not taken is not called saved on '
      'this device', (tester) async {
    final container = ProviderContainer(overrides: [
      strategyProvider.overrideWith(_StoreRefusesCanvas.new),
      durableStrategyOutboxStoreProvider
          .overrideWithValue(MemoryDurableStrategyOutboxStore()),
      authProvider.overrideWith(_ReadyAuth.new),
      convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
      convexConnectionSnapshotProvider.overrideWith((ref) => true),
      cloudMediaUploadQueueProvider.overrideWith(_EmptyMediaQueue.new),
      activePageLiveSyncProvider.overrideWith(_IdleLiveSync.new),
    ]);
    container.read(strategySaveStateProvider.notifier)
      ..beginStoreOwned()
      ..noteStoreAheadOfServer(const StoreMatchesServer());
    await _pressSave(tester, container);

    expect(find.textContaining('Saved on this device'), findsNothing);
    expect(find.text(saveFailedMessage), findsOneWidget);
    await _finish(tester, container);
  });

  testWidgets('Ctrl+S offline says the changes wait on this computer',
      (tester) async {
    final container = ProviderContainer(overrides: [
      strategyProvider.overrideWith(_StoreTakesCanvas.new),
      currentStrategyCapabilitiesProvider
          .overrideWithValue(StrategyCapabilities.fullAccess()),
      durableStrategyOutboxStoreProvider
          .overrideWithValue(MemoryDurableStrategyOutboxStore()),
      authProvider.overrideWith(_ReadyAuth.new),
      convexConnectionProvider.overrideWith((ref) => Stream.value(false)),
      convexConnectionSnapshotProvider.overrideWith((ref) => false),
      cloudMediaUploadQueueProvider.overrideWith(_EmptyMediaQueue.new),
      activePageLiveSyncProvider.overrideWith(_IdleLiveSync.new),
    ]);
    container.read(strategySaveStateProvider.notifier)
      ..beginStoreOwned()
      ..noteStoreAheadOfServer(const StoreSending(2));
    // The editor's sync button watches this.
    container.listen(cloudSyncStatusProvider, (_, __) {});
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: ToastificationWrapper(
          child: ShadApp(
            builder: (context, child) => GlobalShortcuts(child: child!),
            home: const Scaffold(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(
      find.text('Offline · 2 changes saved on this computer'),
      findsOneWidget,
    );
    await _finish(tester, container);
  });

  group('local', () {
    testWidgets('a save that throws is not called saved', (tester) async {
      final container = _localContainer(
        () => _LocalStrategy((_) async => throw StateError('disk full')),
      );
      await _pressSave(tester, container);

      expect(find.text(saveFailedMessage), findsOneWidget);
      expect(find.text('Saved'), findsNothing);
      await _finish(tester, container);
    });

    testWidgets('a save that never wrote the library is not called saved',
        (tester) async {
      // saveToHive returns quietly when the strategy is missing from the
      // library: nothing throws, and nothing was written.
      final container = _localContainer(
        () => _LocalStrategy((_) async {}),
      );
      await _pressSave(tester, container);

      expect(find.text(saveFailedMessage), findsOneWidget);
      expect(find.text('Saved'), findsNothing);
      await _finish(tester, container);
    });

    testWidgets('a save that wrote the library is saved', (tester) async {
      final container = _localContainer(
        () => _LocalStrategy(
          (ref) async =>
              ref.read(strategySaveStateProvider.notifier).markPersisted(),
        ),
      );
      await _pressSave(tester, container);

      expect(find.text('Saved'), findsOneWidget);
      await _finish(tester, container);
    });
  });
}

Future<void> _pressSave(
    WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: ToastificationWrapper(
        child: ShadApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => saveStrategyNow(context, ref),
                child: const Text('Save now'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Save now'));
  await tester.pumpAndSettle();
}

/// Lets the toast close and the queue's retry timers go with the container.
Future<void> _finish(WidgetTester tester, ProviderContainer container) async {
  await tester.pump(const Duration(seconds: 4));
  await tester.pumpWidget(const SizedBox.shrink());
  container.dispose();
  await tester.pump(const Duration(seconds: 1));
}

ProviderContainer _localContainer(_LocalStrategy Function() strategy) {
  final container = ProviderContainer(overrides: [
    strategyProvider.overrideWith(strategy),
  ]);
  container.read(strategySaveStateProvider);
  return container;
}

class _CloudStrategy extends StrategyProvider {
  @override
  StrategyState build() => const StrategyState(
        strategyId: 'cloud-strategy',
        strategyName: 'Cloud Strategy',
        source: StrategySource.cloud,
        storageDirectory: null,
        isOpen: true,
      );

}

class _StoreRefusesCanvas extends _CloudStrategy {
  @override
  Future<void> forceSaveNow(String id) async {
    ref.read(strategySaveStateProvider.notifier).markDirty();
  }
}

class _StoreTakesCanvas extends _CloudStrategy {
  @override
  Future<void> forceSaveNow(String id) async {}
}

class _LocalStrategy extends StrategyProvider {
  _LocalStrategy(this.save);

  final Future<void> Function(Ref ref) save;

  @override
  StrategyState build() => const StrategyState(
        strategyId: 'local-strategy',
        strategyName: 'Local Strategy',
        source: StrategySource.local,
        storageDirectory: null,
        isOpen: true,
      );

  @override
  Future<void> forceSaveNow(String id) => save(ref);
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

class _EmptyMediaQueue extends CloudMediaUploadQueueNotifier {
  @override
  CloudMediaUploadQueueState build() => const CloudMediaUploadQueueState(
        jobs: [],
        isProcessing: false,
      );
}

class _IdleLiveSync extends ActivePageLiveSyncNotifier {
  @override
  ActivePageLiveSyncState build() => const ActivePageLiveSyncState();
}
