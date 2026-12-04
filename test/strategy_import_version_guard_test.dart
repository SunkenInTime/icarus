import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'library_store/unit_harness.dart'
    show
        closeStoreLibraries,
        reloadStoreLibrary,
        storedStrategies,
        useStoreLibrary;
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/strategy/strategy_import_export.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('version guard allows current and older versions', () {
    expect(
      () => StrategyImportExportService.throwIfImportedVersionIsTooNewForTest(
        Settings.versionNumber,
      ),
      returnsNormally,
    );
    expect(
      () => StrategyImportExportService.throwIfImportedVersionIsTooNewForTest(
        Settings.versionNumber - 1,
      ),
      returnsNormally,
    );
  });

  test('newer-version import is blocked before persistence', () async {
    final tempDir =
        await Directory.systemTemp.createTemp('icarus-import-test-');
    Hive.init(tempDir.path);
    registerIcarusAdapters(Hive);
    await useStoreLibrary();
    const box = storedStrategies;

    final badVersionFile = File('${tempDir.path}/newer.ica');
    await badVersionFile.writeAsString(
      jsonEncode({
        'versionNumber': Settings.versionNumber + 1,
      }),
    );

    final container = ProviderContainer();
    addTearDown(container.dispose);

    await expectLater(
      StrategyImportExportService(container)
          .loadFromFilePath(badVersionFile.path),
      throwsA(isA<NewerVersionImportException>()),
    );

    await reloadStoreLibrary();
    expect(box.isEmpty, isTrue);

    await closeStoreLibraries();
    await Hive.close();
    await tempDir.delete(recursive: true);
  });
}
