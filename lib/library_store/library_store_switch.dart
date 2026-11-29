import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/config/drive_build.dart';

const shadowReachable = driveBuild || kDebugMode;

sealed class LibraryStoreSwitch {
  const LibraryStoreSwitch();
}

final class StoreSwitchOff extends LibraryStoreSwitch {
  const StoreSwitchOff();
}

final class StoreSwitchStore extends LibraryStoreSwitch {
  const StoreSwitchStore();
}

sealed class CloudStoreSwitch {
  const CloudStoreSwitch();
}

final class CloudStoreOff extends CloudStoreSwitch {
  const CloudStoreOff();
}

final class CloudStoreSend extends CloudStoreSwitch {
  const CloudStoreSend({this.ownsEditor = false});

  final bool ownsEditor;
}

final class LibraryStoreLaunch {
  const LibraryStoreLaunch._(this.choice, this.cloud, this.otherArgs);

  static const shadowFlag = '--library-store=shadow';
  static const mirrorFlag = '--library-store=mirror';
  static const readFlag = '--library-store=read';
  static const opsFlag = '--library-store=ops';
  static const storeFlag = '--library-store=store';
  static const offFlag = '--library-store=off';
  static const cloudStoreFlag = '--cloud-store=';
  static const cloudStoreQueryParameter = 'cloud-store';
  static const cloudSendFlag = '${cloudStoreFlag}send';
  static const cloudOwnFlag = '${cloudStoreFlag}own';
  static const cloudShadowFlag = '${cloudStoreFlag}shadow';

  final LibraryStoreSwitch choice;
  final CloudStoreSwitch cloud;
  final List<String> otherArgs;

  static LibraryStoreLaunch parse(
    List<String> args, {
    required bool mayShadow,
    Uri? page,
  }) {
    final fromPage = page?.queryParameters[cloudStoreQueryParameter];
    if (fromPage != null) args = ['$cloudStoreFlag$fromPage', ...args];
    final others = <String>[];
    LibraryStoreSwitch choice = const StoreSwitchOff();
    CloudStoreSwitch cloud = const CloudStoreOff();
    for (final argument in args) {
      switch (argument) {
        case shadowFlag || mirrorFlag || readFlag || opsFlag:
          choice = const StoreSwitchOff();
        case storeFlag:
          choice =
              mayShadow ? const StoreSwitchStore() : const StoreSwitchOff();
        case offFlag:
          choice = const StoreSwitchOff();
        case cloudSendFlag:
          cloud = mayShadow ? const CloudStoreSend() : const CloudStoreOff();
        case cloudOwnFlag:
          cloud = mayShadow
              ? const CloudStoreSend(ownsEditor: true)
              : const CloudStoreOff();
        case final unknown when unknown.startsWith(cloudStoreFlag) && mayShadow:
          throw ArgumentError.value(
            unknown,
            'args',
            '--cloud-store has no value '
                '"${unknown.substring(cloudStoreFlag.length)}"; it takes send or own',
          );
        case cloudShadowFlag:
          cloud = const CloudStoreOff();
        case _:
          others.add(argument);
      }
    }
    return LibraryStoreLaunch._(choice, cloud, List.unmodifiable(others));
  }
}

final libraryStoreSwitchProvider = Provider<LibraryStoreSwitch>(
  (ref) => const StoreSwitchOff(),
);

final cloudStoreSwitchProvider = Provider<CloudStoreSwitch>(
  (ref) => const CloudStoreOff(),
);
