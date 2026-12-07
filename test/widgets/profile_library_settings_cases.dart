import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/form_factor.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/widgets/dialogs/auth/auth_dialog.dart';
import 'package:icarus/widgets/library_title_strip.dart';
import 'package:icarus/widgets/map_theme_settings_section.dart';
import 'package:icarus/widgets/settings_tab.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:toastification/toastification.dart';

void main() {
  late Directory tempDir;

  setUpAll(() {
    registerIcarusAdapters(Hive);
    CoordinateSystem(playAreaSize: const Size(1920, 1080));
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('icarus-profile-');
    Hive.init(tempDir.path);
    await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
    await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
    await MapThemeProfilesProvider.bootstrap();
  });

  tearDown(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  testWidgets('signed in, the account menu opens Settings on Profile',
      (tester) async {
    _desktopWindow(tester);
    await tester.pumpWidget(_app(_strip(), auth: _DiscordAccount.new));

    await tester.tap(find.byKey(const ValueKey('library-account-action')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-account-settings')));
    await tester.pumpAndSettle();

    expect(find.byType(SettingsTab), findsOneWidget);
    expect(find.byKey(const ValueKey('account-signed-in')), findsOneWidget);
    expect(find.text('Coach'), findsOneWidget);
    expect(find.text('Discord'), findsOneWidget);
    expect(find.text('Cloud sync active'), findsOneWidget);
    expect(find.text('Current strategy'), findsNothing);
  });

  testWidgets('signed out, Log In still logs in in one click', (tester) async {
    _desktopWindow(tester);
    await tester.pumpWidget(_app(_strip()));

    await tester.tap(find.byKey(const ValueKey('library-account-action')));
    await tester.pumpAndSettle();

    expect(find.byType(AuthDialog), findsOneWidget);
    expect(find.byType(SettingsTab), findsNothing);
  });

  testWidgets('signed out, the chevron beside Log In opens Settings',
      (tester) async {
    _desktopWindow(tester);
    await tester.pumpWidget(_app(_strip()));

    await tester.tap(find.byKey(const ValueKey('library-account-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-account-settings')));
    await tester.pumpAndSettle();

    expect(find.byType(AuthDialog), findsNothing);
    expect(find.byType(SettingsTab), findsOneWidget);
    expect(find.byKey(const ValueKey('account-signed-out')), findsOneWidget);
    expect(
      find.text('Sign in to sync strategies to the cloud and share them.'),
      findsOneWidget,
    );
  });

  testWidgets(
      'in the library, the rail has no strategy sections and Map theme sits '
      'with the app-wide settings', (tester) async {
    _desktopWindow(tester);
    await tester.pumpWidget(_app(const SettingsTab()));
    await tester.pump();

    expect(find.text('Current strategy'), findsNothing);
    expect(find.text('App-wide'), findsNothing);
    expect(find.text('Object styling'), findsNothing);
    expect(find.byKey(const ValueKey('account-signed-out')), findsOneWidget);

    await tester.tap(find.text('Map theme'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('global-settings')), findsOneWidget);
    expect(find.byType(MapThemeSettingsSection), findsOneWidget);
    expect(find.text('Workspace map visibility'), findsOneWidget);
  });

  testWidgets(
      'in the editor, Settings opens on the strategy and falls back to '
      'Profile when the strategy closes', (tester) async {
    _desktopWindow(tester);
    await tester.pumpWidget(
      _app(const SettingsTab(), strategy: _ClosableStrategy.new),
    );
    await tester.pump();

    expect(find.text('Current strategy'), findsOneWidget);
    expect(find.text('App-wide'), findsOneWidget);
    expect(find.byKey(const ValueKey('strategy-settings')), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);

    final container =
        ProviderScope.containerOf(tester.element(find.byType(SettingsTab)));
    (container.read(strategyProvider.notifier) as _ClosableStrategy).close();
    await tester.pumpAndSettle();

    expect(find.text('Current strategy'), findsNothing);
    expect(find.byKey(const ValueKey('strategy-settings')), findsNothing);
    expect(find.byKey(const ValueKey('account-signed-out')), findsOneWidget);
  });

  testWidgets('Profile names an email account and its sign-in',
      (tester) async {
    _desktopWindow(tester);
    await tester.pumpWidget(
      _app(const SettingsTab(), auth: _EmailAccount.new),
    );
    await tester.pump();

    expect(find.text('Sam'), findsOneWidget);
    expect(find.text('sam@example.com'), findsOneWidget);
    expect(find.text('Email and password'), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-sign-out')), findsOneWidget);
  });

  testWidgets('Send link emails a password link once and says what happened',
      (tester) async {
    _desktopWindow(tester);
    await tester.pumpWidget(
      ToastificationWrapper(
        child: _app(const SettingsTab(), auth: _ResettableEmailAccount.new),
      ),
    );
    await tester.pump();
    final container =
        ProviderScope.containerOf(tester.element(find.byType(SettingsTab)));
    final auth =
        container.read(authProvider.notifier) as _ResettableEmailAccount;
    final button = find.byKey(const ValueKey('settings-send-password-link'));

    expect(find.text("We'll email a link to set a new one."), findsOneWidget);
    await tester.tap(button);
    await tester.pump();
    expect(auth.requests, ['sam@example.com']);
    expect(tester.widget<ShadButton>(button).onPressed, isNull);

    auth.answer.complete((message: 'Link on its way', sent: true));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('Link on its way'), findsOneWidget);
    expect(tester.widget<ShadButton>(button).onPressed, isNotNull);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('an account with no email has no password row', (tester) async {
    _desktopWindow(tester);
    await tester.pumpWidget(
      _app(const SettingsTab(), auth: _DiscordAccount.new),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('account-signed-in')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings-send-password-link')),
      findsNothing,
    );
  });

  for (final (name, strategy) in [
    ('library', null),
    ('editor', _ClosableStrategy.new),
  ]) {
    testWidgets('on a phone, $name Settings fills the screen in one column',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      FormFactor.debugOverride = FormFactor.phone;
      addTearDown(() => FormFactor.debugOverride = null);

      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showSettingsDialog(context),
              child: const Text('open'),
            ),
          ),
          auth: _DiscordAccount.new,
          strategy: strategy,
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(SettingsTab)), const Size(390, 844));
      expect(find.text('Keybinds'), findsNothing);
      expect(find.text('Current strategy'), findsNothing);
      expect(find.byKey(const ValueKey('account-signed-in')), findsOneWidget);
      expect(find.byType(MapThemeSettingsSection), findsOneWidget);
      expect(find.text('Object styling'),
          strategy == null ? findsNothing : findsOneWidget);
      expect(find.byKey(const ValueKey('settings-version')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('settings-close')));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsTab), findsNothing);
    });
  }
}

void _desktopWindow(WidgetTester tester) {
  tester.view.physicalSize = const Size(1440, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.platformDispatcher.textScaleFactorTestValue = 0.5;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Widget _app(
  Widget child, {
  AuthProvider Function() auth = _SignedOut.new,
  StrategyProvider Function()? strategy,
}) {
  return ProviderScope(
    overrides: [
      authProvider.overrideWith(auth),
      if (strategy != null) strategyProvider.overrideWith(strategy),
    ],
    child: ShadApp(home: Scaffold(body: child)),
  );
}

Widget _strip() {
  return SizedBox(
    width: 1200,
    height: 40,
    child: LibraryTitleStrip(
      onCreateStrategy: () {},
      onCreateFolder: () {},
      onImportIca: () {},
      onImportBackup: () {},
      onExportLibrary: () {},
    ),
  );
}

class _ClosableStrategy extends StrategyProvider {
  @override
  StrategyState build() => const StrategyState(
        strategyId: 'local-strategy',
        strategyName: 'Local Strategy',
        source: StrategySource.local,
        storageDirectory: null,
        isOpen: true,
      );

  void close() => state = const StrategyState(storageDirectory: null);
}

class _SignedOut extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState.fromSession(null);
}

AppAuthState _signedIn({
  required String provider,
  required Map<String, dynamic> metadata,
  String? email,
}) {
  return AppAuthState(
    isLoading: false,
    isAuthenticated: true,
    isConvexUserReady: true,
    convexAuthStatus: ConvexAuthStatus.ready,
    user: User(
      id: 'account-a',
      appMetadata: <String, dynamic>{'provider': provider},
      userMetadata: metadata,
      aud: 'authenticated',
      email: email,
      createdAt: '2026-01-01T00:00:00.000Z',
    ),
  );
}

class _DiscordAccount extends AuthProvider {
  @override
  AppAuthState build() => _signedIn(
        provider: 'discord',
        metadata: <String, dynamic>{'full_name': 'Coach'},
      );
}

class _ResettableEmailAccount extends _EmailAccount {
  final requests = <String>[];
  final answer = Completer<({String message, bool sent})>();

  @override
  Future<({String message, bool sent})> sendPasswordReset(String email) {
    requests.add(email);
    return answer.future;
  }
}

class _EmailAccount extends AuthProvider {
  @override
  AppAuthState build() => _signedIn(
        provider: 'email',
        metadata: <String, dynamic>{'full_name': 'Sam'},
        email: 'sam@example.com',
      );
}
