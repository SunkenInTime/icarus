
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/screenshot_provider.dart';
import 'package:icarus/providers/text_draft_provider.dart';
import 'package:icarus/providers/text_provider.dart';
import 'package:icarus/widgets/canvas_draggable.dart';
import 'package:icarus/widgets/draggable_widgets/text/placed_text_builder.dart';
import 'package:icarus/widgets/draggable_widgets/text/formatted_text_view.dart';
import 'package:icarus/widgets/draggable_widgets/text/text_widget.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

class _NoopActionProvider extends ActionProvider {
  @override
  List<UserAction> build() => [];

  @override
  void addAction(UserAction action) {
    state = [...state, action];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  CoordinateSystem(playAreaSize: const Size(1920, 1080));

  ProviderContainer createContainer() {
    final container = ProviderContainer(
      overrides: [actionProvider.overrideWith(_NoopActionProvider.new)],
    );
    addTearDown(container.dispose);
    return container;
  }

  Widget buildTextHarness(ProviderContainer container, {String marker = 'a'}) {
    return UncontrolledProviderScope(
      container: container,
      child: ShadApp(
        home: Scaffold(
          body: Column(
            children: [
              Text(marker),
              Consumer(
                builder: (context, ref, _) {
                  final placedText = ref.watch(textProvider).first;
                  return TextWidget(
                    id: placedText.id,
                    text: placedText.text,
                    size: placedText.size,
                    fontSize: placedText.fontSize,
                    tagColorValue: placedText.tagColorValue,
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget buildPlacedTextHarness(ProviderContainer container) {
    return UncontrolledProviderScope(
      container: container,
      child: ShadApp(
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) {
              final placedText = ref.watch(textProvider).first;
              return Stack(
                children: [
                  PlacedTextBuilder(
                    size: placedText.size,
                    placedText: placedText,
                    isAttack: true,
                    onDragEnd: (_) {},
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget buildFeedbackParityHarness() {
    return const ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextWidget(
                id: 'editable',
                text: 'same text\nsecond line',
                size: 220,
                fontSize: 16,
                isFeedback: false,
              ),
              SizedBox(height: 16),
              TextWidget(
                id: 'feedback',
                text: 'same text\nsecond line',
                size: 220,
                fontSize: 16,
                isFeedback: true,
              ),
            ],
          ),
        ),
      ),
    );
  }

  testWidgets('draft text commits when the widget is torn down',
      (tester) async {
    final container = createContainer();
    container.read(textProvider.notifier).fromHive([
      PlacedText(id: 'text-1', position: const Offset(10, 20))..text = 'before',
    ]);

    await tester.pumpWidget(buildTextHarness(container));
    await tester.tap(find.byType(FormattedTextView));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'edited');
    await tester.pump();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SizedBox.shrink()),
      ),
    );
    await tester.pump();

    expect(container.read(textProvider).single.text, 'edited');
  });

  testWidgets('semantics text changes enter the draft and commit pipeline',
      (tester) async {
    final semanticsHandle = tester.ensureSemantics();
    final container = createContainer();
    container.read(textProvider.notifier).fromHive([
      PlacedText(id: 'text-1', position: const Offset(10, 20))..text = 'before',
    ]);

    await tester.pumpWidget(buildTextHarness(container));

    await tester.tap(find.byType(FormattedTextView));
    await tester.pump();
    await tester.tap(find.byType(TextField));
    await tester.pump();
    final placedText = find.semantics.byLabel('Placed text');
    expect(placedText, findsOneWidget);
    tester.semantics.performAction(
      placedText,
      SemanticsAction.setText,
      args: 'edited through semantics',
    );
    await tester.pump();

    expect(
      container.read(textDraftProvider),
      {'text-1': 'edited through semantics'},
    );
    expect(container.read(textProvider).single.text, 'before');

    final field = tester.widget<TextField>(find.byType(TextField));
    field.focusNode!.unfocus();
    await tester.pump();

    expect(container.read(textDraftProvider), isEmpty);
    expect(
      container.read(textProvider).single.text,
      'edited through semantics',
    );
    semanticsHandle.dispose();
  });

  testWidgets('controller text changes enter the draft pipeline',
      (tester) async {
    final container = createContainer();
    container.read(textProvider.notifier).fromHive([
      PlacedText(id: 'text-1', position: const Offset(10, 20))..text = 'before',
    ]);

    await tester.pumpWidget(buildTextHarness(container));
    await tester.tap(find.byType(FormattedTextView));
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    field.controller!.value = const TextEditingValue(
      text: 'edited through controller',
      selection: TextSelection.collapsed(offset: 25),
    );
    await tester.pump();

    expect(
      container.read(textDraftProvider),
      {'text-1': 'edited through controller'},
    );
    expect(container.read(textProvider).single.text, 'before');
  });

  testWidgets(
      'drag start commits the draft before the drag lifecycle swaps children',
      (tester) async {
    final container = createContainer();
    container.read(textProvider.notifier).fromHive([
      PlacedText(id: 'text-1', position: const Offset(10, 20))..text = 'before',
    ]);

    await tester.pumpWidget(buildPlacedTextHarness(container));
    await tester.tap(find.byType(FormattedTextView));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'edited during drag');
    await tester.pump();

    final draggable = tester.widget<CanvasDraggable<PlacedText>>(
      find.byType(CanvasDraggable<PlacedText>),
    );
    draggable.onDragStarted?.call();
    await tester.pump();

    expect(container.read(textProvider).single.text, 'edited during drag');
  });

  testWidgets('commitAllDrafts flushes the latest focused draft without blur',
      (tester) async {
    final container = createContainer();
    container.read(textProvider.notifier).fromHive([
      PlacedText(id: 'text-1', position: const Offset(10, 20))..text = 'before',
    ]);

    await tester.pumpWidget(buildTextHarness(container));
    await tester.tap(find.byType(FormattedTextView));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'saved draft');
    await tester.pump();

    container.read(textDraftProvider.notifier).commitAllDrafts();
    await tester.pump();

    expect(container.read(textProvider).single.text, 'saved draft');
  });

  testWidgets('focused text survives unrelated parent rebuilds',
      (tester) async {
    final container = createContainer();
    container.read(textProvider.notifier).fromHive([
      PlacedText(id: 'text-1', position: const Offset(10, 20))..text = 'before',
    ]);

    await tester.pumpWidget(buildTextHarness(container, marker: 'a'));
    await tester.tap(find.byType(FormattedTextView));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'draft survives rebuild');
    await tester.pump();

    await tester.pumpWidget(buildTextHarness(container, marker: 'b'));
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'draft survives rebuild');
    expect(container.read(textProvider).single.text, 'before');
  });

  testWidgets('feedback widget matches editable widget size', (tester) async {
    await tester.pumpWidget(buildFeedbackParityHarness());
    await tester.pump();

    final editableSize = tester.getSize(find.byType(TextWidget).first);
    final feedbackSize = tester.getSize(find.byType(TextWidget).last);

    expect(feedbackSize.width, editableSize.width);
    expect(feedbackSize.height, editableSize.height);
  });

  testWidgets('text widget starts single-line and grows instead of scrolling',
      (tester) async {
    final container = createContainer();
    container.read(textProvider.notifier).fromHive([
      PlacedText(
        id: 'text-1',
        position: const Offset(10, 20),
        size: 80,
        fontSize: 16,
        sizeVersion: worldSizedMediaVersion,
      )..text = 'ew',
    ]);

    await tester.pumpWidget(buildTextHarness(container));
    await tester.pump();

    await tester.tap(find.byType(FormattedTextView));
    await tester.pump();

    final initialSize = tester.getSize(find.byType(TextWidget));
    expect(initialSize.height, lessThan(64));

    await tester.enterText(
      find.byType(TextField),
      'this text wraps onto a few lines',
    );
    await tester.pump();

    final wrappedSize = tester.getSize(find.byType(TextWidget));
    expect(wrappedSize.height, greaterThan(initialSize.height));

    final scrollableFinder = find.descendant(
      of: find.byType(TextField),
      matching: find.byType(Scrollable),
    );
    final scrollableState =
        tester.state<ScrollableState>(scrollableFinder.first);
    final scrollable = tester.widget<Scrollable>(scrollableFinder.first);
    expect(scrollable.axisDirection, AxisDirection.down);
    expect(
      scrollableState.position.maxScrollExtent,
      0,
      reason: 'wrappedSize=$wrappedSize',
    );
  });

  testWidgets('side switch leaves multiline text stored canonically',
      (tester) async {
    final container = createContainer();
    final placedText = PlacedText(
      id: 'text-1',
      position: const Offset(10, 20),
      size: 220,
      fontSize: 16,
      sizeVersion: worldSizedMediaVersion,
    )..text = 'same text\nsecond line';

    container.read(textProvider.notifier).fromHive([placedText]);
    await tester.pumpWidget(buildTextHarness(container));
    await tester.pump();

    final renderedSize = tester.getSize(find.byType(TextWidget));
    container.read(mapProvider.notifier).switchSide();
    expect(renderedSize, isNot(Size.zero));
    expect(container.read(textProvider).single.position, placedText.position);
  });

  testWidgets(
      'single-line text remains canonical after deterministic measurement',
      (tester) async {
    final container = createContainer();
    final placedText = PlacedText(
      id: 'text-1',
      position: const Offset(10, 20),
      size: 220,
      fontSize: 16,
      sizeVersion: worldSizedMediaVersion,
    )..text = 'one line';

    container.read(textProvider.notifier).fromHive([placedText]);
    await tester.pumpWidget(buildTextHarness(container));
    await tester.pump();

    final renderedSize = tester.getSize(find.byType(TextWidget));
    container.read(mapProvider.notifier).switchSide();
    expect(renderedSize, isNot(Size.zero));
    expect(container.read(textProvider).single.position, placedText.position);
  });

  testWidgets('screenshot text stays read-only across page updates',
      (tester) async {
    final container = createContainer();
    container.read(screenshotProvider.notifier).setIsScreenShot(true);
    container.read(textProvider.notifier).fromHive([
      PlacedText(id: 'text-1', position: const Offset(10, 20))
        ..text = 'first page',
    ]);

    await tester.pumpWidget(buildTextHarness(container));
    await tester.pump();

    expect(find.byType(FormattedTextView), findsOneWidget);

    container.read(textProvider.notifier).fromHive([
      PlacedText(id: 'text-1', position: const Offset(10, 20))
        ..text = 'next page',
    ]);
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byType(FormattedTextView), findsOneWidget);
    expect(find.text('next page'), findsOneWidget);
  });

  testWidgets('tap enters editing and tapping outside commits formatted text',
      (tester) async {
    final container = createContainer();
    container.read(textProvider.notifier).fromHive([
      PlacedText(id: 'text-1', position: const Offset(10, 20))..text = 'before',
    ]);

    await tester.pumpWidget(buildTextHarness(container));
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.byType(FormattedTextView));
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);

    await tester.enterText(find.byType(TextField), '**edited**');
    await tester.pump();
    await tester.tap(find.text('a'));
    await tester.pump();

    expect(find.byType(TextField), findsNothing);
    expect(find.byType(FormattedTextView), findsOneWidget);
    expect(container.read(textProvider).single.text, '**edited**');
  });

  for (final text in ['A site execute', '', 'a\n- b\n- c']) {
    testWidgets('text card height stays stable while editing: $text',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: ShadApp(
            home: Scaffold(
              body: TextWidget(
                id: 'text-height-${text.hashCode}',
                text: text,
                size: 220,
                fontSize: 16,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final before = tester.getSize(find.byType(TextWidget));
      await tester.tap(find.byType(FormattedTextView));
      await tester.pumpAndSettle();

      expect(tester.getSize(find.byType(TextWidget)), before);
    });
  }
}
