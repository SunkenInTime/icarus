import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/shortcut_info.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/strategy_opening_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/services/clipboard_service.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/widgets/canvas_paste.dart';
import 'package:icarus/widgets/image_drop_target.dart';
import 'package:image/image.dart' as img;
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';

class _OpenStrategy extends StrategyProvider {
  _OpenStrategy(this.source);

  final StrategySource source;

  @override
  StrategyState build() => StrategyState(
        strategyId: 'strategy-a',
        strategyName: null,
        source: source,
        storageDirectory: null,
        isOpen: true,
      );

  @override
  void setUnsaved() {}
}

class _HeldImages extends PlacedImageProvider {
  final saved = <String>[];
  Completer<void>? hold;

  @override
  Future<void> saveSecureImage(
    Uint8List imageBytes,
    String imageID,
    String fileExtenstion, {
    required String? strategyId,
  }) async {
    saved.add(imageID);
    await hold?.future;
  }
}

class _Uploads extends CloudMediaUploadQueueNotifier {
  final staged = <String>{};
  Completer<void>? hold;

  @override
  CloudMediaUploadQueueState build() =>
      const CloudMediaUploadQueueState(jobs: [], isProcessing: false);

  @override
  Future<void> enqueuePlacedImageUpload({
    required String imagePublicId,
    String? strategyPublicId,
    String? fileExtension,
    String? mimeType,
    int? width,
    int? height,
  }) async {
    staged.add(imagePublicId);
    await hold?.future;
  }

  @override
  Future<void> discardStagedUpload(String assetPublicId) async =>
      staged.remove(assetPublicId);

  @override
  Future<void> commitStagedMediaReferences({
    required String strategyPublicId,
    required Iterable<String> assetPublicIds,
  }) async {}
}

enum _Leaves { anotherPage, anotherStrategyOpening, theSamePageReopened }

void main() {
  final picture = Uint8List.fromList(
    img.encodePng(img.Image(width: 2, height: 1)),
  );
  late _HeldImages images;
  late _Uploads uploads;
  late ProviderContainer container;

  Future<void> pumpEditor(WidgetTester tester, StrategySource source) async {
    final support = Directory.systemTemp.createTempSync('icarus-pictures-');
    addTearDown(() => support.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => support.path,
    );
    CoordinateSystem(playAreaSize: const Size(1920, 1080));
    images = _HeldImages();
    uploads = _Uploads();
    container = ProviderContainer(
      overrides: [
        strategyProvider.overrideWith(() => _OpenStrategy(source)),
      l10nProvider.overrideWithValue(
        lookupAppLocalizations(const Locale('en')),
      ),
        currentStrategyCapabilitiesProvider.overrideWithValue(
          StrategyCapabilities.fullAccess(),
        ),
        platformPolicyProvider.overrideWithValue(PlatformPolicy.desktop),
        placedImageProvider.overrideWith(() => images),
        cloudMediaUploadQueueProvider.overrideWith(() => uploads),
      ],
    );
    addTearDown(container.dispose);
    container.read(strategyPageSessionProvider.notifier).setStateForTest(
          container
              .read(strategyPageSessionProvider)
              .copyWith(activePageId: 'page-1'),
        );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: ToastificationWrapper(
          child: ShadApp(
            home: Shortcuts(
              shortcuts: ShortcutInfo.globalShortcutsFor(const {}),
              child: CanvasPaste(
                readPicture: () async => ClipboardImage(
                  picture,
                  name: 'p',
                  saved: Future.value(picture),
                ),
                child: const Scaffold(
                  body: ImageDropTarget(
                    child: Focus(autofocus: true, child: SizedBox.expand()),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> realTime(WidgetTester tester) async {
    for (var turn = 0; turn < 25; turn++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }

  Future<void> drop(WidgetTester tester, int count) async {
    final folder = Directory.systemTemp.createTempSync('icarus-drop-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final files = [
      for (var i = 0; i < count; i++)
        File('${folder.path}/$i.png')..writeAsBytesSync(picture),
    ];
    await tester.runAsync(() async {
      tester.widget<DropTarget>(find.byType(DropTarget)).onDragDone!(
        DropDoneDetails(
          files: [for (final file in files) DropItemFile(file.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
    });
    await realTime(tester);
  }

  Future<void> paste(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await realTime(tester);
  }

  void leave(_Leaves how) {
    final opens = container.read(strategyOpeningProvider.notifier);
    switch (how) {
      case _Leaves.anotherPage:
        container.read(strategyPageSessionProvider.notifier).setStateForTest(
              container
                  .read(strategyPageSessionProvider)
                  .copyWith(activePageId: 'page-2'),
            );
      case _Leaves.anotherStrategyOpening:
        opens.begin('strategy-b', source: StrategySource.cloud);
      case _Leaves.theSamePageReopened:
        opens.settle(opens.begin('strategy-a', source: StrategySource.local));
    }
    images.fromHive([]);
  }

  Future<void> expectRefused(WidgetTester tester) async {
    await realTime(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(placedImageProvider).images, isEmpty);
    expect(container.read(actionProvider), isEmpty);
    expect(uploads.staged, isEmpty);
    expect(find.textContaining('The page changed'), findsOneWidget);
    toastification.dismissAll(delayForAnimation: false);
    await tester.pump(const Duration(seconds: 1));
  }

  for (final how in _Leaves.values) {
    testWidgets(
        'a pasted picture still being saved when the player leaves '
        '(${how.name}) lands nowhere, and they are told', (tester) async {
      await pumpEditor(tester, StrategySource.local);
      final hold = images.hold = Completer<void>();
      await paste(tester);
      expect(images.saved, hasLength(1));

      leave(how);
      hold.complete();

      await expectRefused(tester);
    });

    testWidgets(
        'a picture whose upload is being staged when the player leaves '
        '(${how.name}) lands nowhere and its upload goes', (tester) async {
      await pumpEditor(tester, StrategySource.cloud);
      final hold = uploads.hold = Completer<void>();
      await drop(tester, 1);
      expect(uploads.staged, hasLength(1));

      leave(how);
      hold.complete();

      await expectRefused(tester);
    });
  }

  testWidgets(
      'three pictures dropped at once all belong to the page they were '
      'dropped on: leaving during the second keeps it and the third off the '
      'next page, and the player is told once', (tester) async {
    await pumpEditor(tester, StrategySource.local);
    final first = images.hold = Completer<void>();
    await drop(tester, 3);
    images.hold = Completer<void>();
    first.complete();
    await realTime(tester);
    expect(container.read(placedImageProvider).images, hasLength(1));
    expect(images.saved, hasLength(2));

    leave(_Leaves.anotherPage);
    container.read(actionProvider.notifier).resetActionState();
    images.hold!.complete();

    await expectRefused(tester);
    expect(images.saved, hasLength(2));
  });

  testWidgets('three pictures dropped at once and left alone all land', (
    tester,
  ) async {
    await pumpEditor(tester, StrategySource.local);

    await drop(tester, 3);
    await realTime(tester);

    expect(container.read(placedImageProvider).images, hasLength(3));
  });
}
