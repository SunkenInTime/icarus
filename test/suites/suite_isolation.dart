import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:toastification/toastification.dart';

void suiteGroup(String name, void Function() body) {
  group(name, () {
    HttpOverrides? savedHttpOverrides;
    setUpAll(() {
      savedHttpOverrides = HttpOverrides.current;
    });
    tearDownAll(() async {
      await Hive.close();
      LocalLibrary.source = const NoLocalLibrary();
      toastification.managers.clear();
      debugDefaultTargetPlatformOverride = null;
      HttpOverrides.global = savedHttpOverrides;
    });
    body();
  });
}
