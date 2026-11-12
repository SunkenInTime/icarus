import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:icarus/const/update_checker.dart';
import 'package:icarus/providers/update_status_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final _storeOnlyOnWindows =
    Platform.isWindows ? false : 'Store update checks only run on Windows';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    UpdateChecker.fetchVersionInfoOverride = null;
    UpdateChecker.windowsStoreCheckOverride = null;
  });

  test('windows native signal returns update available', () async {
    UpdateChecker.windowsStoreCheckOverride = () async {
      return <String, dynamic>{
        'source': 'windows_store',
        'isSupported': true,
        'isUpdateAvailable': true,
      };
    };
    UpdateChecker.fetchVersionInfoOverride = () async {
      return <String, dynamic>{
        'current_version': '3.2.0',
        'current_version_number': '41',
        'release_notes': 'Store release notes',
      };
    };

    final result = await UpdateChecker.checkForUpdateSignal(
      isWebOverride: false,
      isWindowsOverride: true,
    );

    expect(result.isSupported, isTrue);
    expect(result.isUpdateAvailable, isTrue);
    expect(result.source, 'windows_store');
    expect(result.remoteVersion, '3.2.0');
    expect(result.releaseNotes, 'Store release notes');
  });

  test('unsupported windows native signal falls back to remote update check',
      () async {
    UpdateChecker.windowsStoreCheckOverride = () async {
      return <String, dynamic>{
        'source': 'windows_store',
        'isSupported': false,
        'isUpdateAvailable': false,
        'message': 'No package identity',
      };
    };
    UpdateChecker.fetchVersionInfoOverride = () async {
      return <String, dynamic>{
        'current_version': '9.9.9',
        'current_version_number': '999',
        'release_notes': 'Test release',
      };
    };

    final result = await UpdateChecker.checkForUpdateSignal(
      isWebOverride: false,
      isWindowsOverride: true,
    );

    expect(result.source, 'remote_version_file');
    expect(result.isSupported, isTrue);
    expect(result.isUpdateAvailable, isTrue);
    expect(result.remoteVersion, '9.9.9');
    expect(result.releaseNotes, 'Test release');
  });

  test('windows store-only signal returns store update when supported',
      () async {
    UpdateChecker.windowsStoreCheckOverride = () async {
      return <String, dynamic>{
        'source': 'windows_store',
        'isSupported': true,
        'isUpdateAvailable': true,
      };
    };
    UpdateChecker.fetchVersionInfoOverride = () async {
      return <String, dynamic>{
        'current_version': '3.2.0',
        'current_version_number': '41',
        'release_notes': 'Store release notes',
      };
    };

    final result = await UpdateChecker.checkForWindowsStoreUpdateSignal(
      isWebOverride: false,
      isWindowsOverride: true,
    );

    expect(result.source, 'windows_store');
    expect(result.isSupported, isTrue);
    expect(result.isUpdateAvailable, isTrue);
    expect(result.remoteVersion, '3.2.0');
  });

  test('unsupported windows native signal returns windows result if remote fails',
      () async {
    UpdateChecker.windowsStoreCheckOverride = () async {
      return <String, dynamic>{
        'source': 'windows_store',
        'isSupported': false,
        'isUpdateAvailable': false,
        'message': 'No package identity',
      };
    };
    UpdateChecker.fetchVersionInfoOverride = () async => null;

    final result = await UpdateChecker.checkForUpdateSignal(
      isWebOverride: false,
      isWindowsOverride: true,
    );

    expect(result.source, 'windows_store');
    expect(result.isSupported, isFalse);
    expect(result.isUpdateAvailable, isFalse);
    expect(result.message, 'No package identity');
  });

  test('remote check handles invalid version number deterministically',
      () async {
    UpdateChecker.fetchVersionInfoOverride = () async {
      return <String, dynamic>{
        'current_version': '3.1.3',
        'current_version_number': 'not-an-int',
        'release_notes': 'Bad payload',
      };
    };

    final result = await UpdateChecker.checkForUpdateSignal(
      isWebOverride: false,
      isWindowsOverride: false,
      isLinuxOverride: false,
    );

    expect(result.source, 'remote_version_file');
    expect(result.isSupported, isFalse);
    expect(result.isUpdateAvailable, isFalse);
  });

  test('web never fetches the desktop version file', () async {
    var fetches = 0;
    UpdateChecker.fetchVersionInfoOverride = () async {
      fetches += 1;
      return <String, dynamic>{'current_version_number': '999'};
    };

    final update = await UpdateChecker.checkForUpdateSignal(
      isWebOverride: true,
    );
    final storeUpdate = await UpdateChecker.checkForWindowsStoreUpdateSignal(
      isWebOverride: true,
    );

    expect(fetches, 0);
    for (final result in [update, storeUpdate]) {
      expect(result.isSupported, isFalse);
      expect(result.isUpdateAvailable, isFalse);
    }
  });

  test('linux never fetches the desktop version file or offers its update',
      () async {
    var fetches = 0;
    UpdateChecker.fetchVersionInfoOverride = () async {
      fetches += 1;
      return <String, dynamic>{
        'current_version': '9.9.9',
        'current_version_number': '999',
      };
    };

    final update = await UpdateChecker.checkForUpdateSignal(
      isWebOverride: false,
      isWindowsOverride: false,
      isLinuxOverride: true,
    );
    final storeUpdate = await UpdateChecker.checkForWindowsStoreUpdateSignal(
      isWebOverride: false,
      isWindowsOverride: false,
      isLinuxOverride: true,
    );

    expect(fetches, 0);
    for (final result in [update, storeUpdate]) {
      expect(result.source, 'linux');
      expect(result.isSupported, isFalse);
      expect(result.isUpdateAvailable, isFalse);
    }
  });

  test('provider exposes update result from checker service', () async {
    UpdateChecker.windowsStoreCheckOverride = () async {
      return <String, dynamic>{
        'source': 'windows_store',
        'isSupported': true,
        'isUpdateAvailable': true,
      };
    };
    UpdateChecker.fetchVersionInfoOverride = () async {
      return <String, dynamic>{
        'current_version': '9.9.9',
        'current_version_number': '999',
        'release_notes': 'Provider test release',
      };
    };

    final container = ProviderContainer();
    addTearDown(container.dispose);

    final result = await container.read(appUpdateStatusProvider.future);

    expect(result.source, 'windows_store');
    expect(result.isUpdateAvailable, isTrue);
    expect(result.releaseNotes, 'Provider test release');
  }, skip: _storeOnlyOnWindows);

  test('provider never falls back to the remote check without the Store',
      () async {
    UpdateChecker.windowsStoreCheckOverride = () async {
      return <String, dynamic>{
        'source': 'windows_store',
        'isSupported': false,
        'isUpdateAvailable': false,
        'message': 'No package identity',
      };
    };
    UpdateChecker.fetchVersionInfoOverride = () async {
      return <String, dynamic>{
        'current_version': '9.9.9',
        'current_version_number': '999',
        'release_notes': 'Remote release',
      };
    };

    final container = ProviderContainer();
    addTearDown(container.dispose);

    final result = await container.read(appUpdateStatusProvider.future);

    expect(result.source, 'windows_store');
    expect(result.isSupported, isFalse);
    expect(result.isUpdateAvailable, isFalse);
    expect(result.message, 'No package identity');
  }, skip: _storeOnlyOnWindows);

  test('windows native checker exception returns safe non-crashing result',
      () async {
    UpdateChecker.windowsStoreCheckOverride = () async {
      throw Exception('simulated native failure');
    };

    final result = await UpdateChecker.checkForUpdateSignal(
      isWebOverride: false,
      isWindowsOverride: true,
    );

    expect(result.source, 'windows_store');
    expect(result.isSupported, isFalse);
    expect(result.isUpdateAvailable, isFalse);
    expect(result.message, isNotNull);
  });

  test('windows native checker platform exception returns safe result',
      () async {
    UpdateChecker.windowsStoreCheckOverride = () async {
      throw MissingPluginException('channel unavailable');
    };

    final result = await UpdateChecker.checkForUpdateSignal(
      isWebOverride: false,
      isWindowsOverride: true,
    );

    expect(result.source, 'windows_store');
    expect(result.isSupported, isFalse);
    expect(result.isUpdateAvailable, isFalse);
    expect(result.message, contains('not available'));
  });

  test('windows store-only signal returns unsupported result without remote',
      () async {
    UpdateChecker.windowsStoreCheckOverride = () async {
      return <String, dynamic>{
        'source': 'windows_store',
        'isSupported': false,
        'isUpdateAvailable': false,
        'message': 'No package identity',
      };
    };
    UpdateChecker.fetchVersionInfoOverride = () async {
      throw Exception('remote should not be used for store-only signal');
    };

    final result = await UpdateChecker.checkForWindowsStoreUpdateSignal(
      isWebOverride: false,
      isWindowsOverride: true,
    );

    expect(result.source, 'windows_store');
    expect(result.isSupported, isFalse);
    expect(result.isUpdateAvailable, isFalse);
    expect(result.message, 'No package identity');
  });
}
