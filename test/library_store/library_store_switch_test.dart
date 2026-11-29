import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/library_store/library_store_switch.dart';
import 'package:icarus/startup/hive_store_launch.dart';

void main() {
  test('the store is off when nothing asks for it', () {
    final launch = LibraryStoreLaunch.parse(const ['a.ica'], mayShadow: true);
    expect(launch.choice, isA<StoreSwitchOff>());
    expect(launch.otherArgs, ['a.ica']);
    expect(
      ProviderContainer().read(libraryStoreSwitchProvider),
      isA<StoreSwitchOff>(),
    );
  });

  for (final removed in ['shadow', 'mirror', 'read', 'ops']) {
    for (final mayShadow in [true, false]) {
      test(
          'the removed $removed mode is still taken and stays off '
          '(mayShadow: $mayShadow), so its flag is never opened as a file', () {
        final launch = LibraryStoreLaunch.parse(
          ['--library-store=store', '--library-store=$removed', 'a.ica'],
          mayShadow: mayShadow,
        );
        expect(launch.choice, isA<StoreSwitchOff>());
        expect(launch.otherArgs, ['a.ica']);
      });
    }
  }

  test(
      'a driver or debug build can ask for the library to run on the store; '
      'a build that may not stays off and drops the flag', () {
    expect(
      LibraryStoreLaunch.parse(const ['--library-store=store'], mayShadow: true)
          .choice,
      isA<StoreSwitchStore>(),
    );
    final refused = LibraryStoreLaunch.parse(
      const ['--library-store=store', 'a.ica'],
      mayShadow: false,
    );
    expect(refused.choice, isA<StoreSwitchOff>());
    expect(refused.otherArgs, ['a.ica']);
  });

  test(
      'a build that may not shadow stays off when given the flag, and still drops it',
      () {
    final launch = LibraryStoreLaunch.parse(
      const ['--library-store=shadow', 'a.ica'],
      mayShadow: false,
    );
    expect(launch.choice, isA<StoreSwitchOff>());
    expect(launch.otherArgs, ['a.ica']);
  });

  test(
      'only the exact flags are the switch\'s: everything else reaches the file-open parser unchanged and in order',
      () {
    const args = [
      r'C:\Strats\B site.ica',
      '--library-store=off.ica',
      '--library-store=on',
      '--hive-store-dir=/tmp/store',
      '--library-store',
      'shadow',
      '--library-store=shadow',
      '/home/me/a.ica',
    ];
    final launch = LibraryStoreLaunch.parse(args, mayShadow: true);
    expect(launch.choice, isA<StoreSwitchOff>());
    expect(launch.otherArgs, [
      r'C:\Strats\B site.ica',
      '--library-store=off.ica',
      '--library-store=on',
      '--hive-store-dir=/tmp/store',
      '--library-store',
      'shadow',
      '/home/me/a.ica',
    ]);
    expect(HiveStoreLaunch.parse(launch.otherArgs).fileOpenArgs, [
      r'C:\Strats\B site.ica',
      '--library-store=off.ica',
      '--library-store=on',
      '--library-store',
      'shadow',
      '/home/me/a.ica',
    ]);
  });

  test(
      'the cloud store is off when nothing asks for it, whatever the library store is',
      () {
    final launch = LibraryStoreLaunch.parse(
      const ['--library-store=store', 'a.ica'],
      mayShadow: true,
    );
    expect(launch.choice, isA<StoreSwitchStore>());
    expect(launch.cloud, isA<CloudStoreOff>());
  });

  test(
      'an unknown cloud store value stops the launch as a usage error, and '
      'send is still its own flag', () {
    for (final value in ['shadow', 'mirror', '']) {
      expect(
        () => LibraryStoreLaunch.parse(
          ['${LibraryStoreLaunch.cloudStoreFlag}$value', 'a.ica'],
          mayShadow: true,
        ),
        throwsA(
          isA<ArgumentError>().having(
            (error) => error.message,
            'message',
            '--cloud-store has no value "$value"; it takes send or own',
          ),
        ),
      );
    }

    final both = LibraryStoreLaunch.parse(
      const ['--cloud-store=send', '--library-store=store'],
      mayShadow: true,
    );
    expect(both.cloud, isA<CloudStoreSend>());
    expect(both.choice, isA<StoreSwitchStore>());
    expect(both.otherArgs, isEmpty);
  });

  test(
      'a build that may not shadow keeps the cloud store off and drops the '
      'two flags main dropped; any other value is passed on as main passed it',
      () {
    for (final flag in [
      LibraryStoreLaunch.cloudSendFlag,
      LibraryStoreLaunch.cloudShadowFlag,
    ]) {
      final launch = LibraryStoreLaunch.parse(
        [flag, 'a.ica'],
        mayShadow: false,
      );
      expect(launch.cloud, isA<CloudStoreOff>(), reason: flag);
      expect(launch.otherArgs, ['a.ica'], reason: flag);
    }
    final other = '${LibraryStoreLaunch.cloudStoreFlag}mirror';
    final launch = LibraryStoreLaunch.parse([other, 'a.ica'], mayShadow: false);
    expect(launch.cloud, isA<CloudStoreOff>());
    expect(launch.otherArgs, [other, 'a.ica']);
  });

  test(
      'a web build, which gets no arguments, asks for the cloud store in the '
      "page's address, and a build that may not shadow ignores it", () {
    final page = Uri.parse('https://beta.example/?cloud-store=send');
    expect(
      LibraryStoreLaunch.parse(const [], mayShadow: true, page: page).cloud,
      isA<CloudStoreSend>(),
    );
    expect(
      LibraryStoreLaunch.parse(const [], mayShadow: false, page: page).cloud,
      isA<CloudStoreOff>(),
    );
    expect(
      LibraryStoreLaunch.parse(
        const [],
        mayShadow: true,
        page: Uri.parse('https://beta.example/'),
      ).cloud,
      isA<CloudStoreOff>(),
    );
  });
}
