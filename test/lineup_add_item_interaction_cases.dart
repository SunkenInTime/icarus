import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/map_lines.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/providers/ability_bar_provider.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/canvas_resize_provider.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/snap_to_map_key_provider.dart';
import 'package:icarus/providers/map_lines_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/widgets/canvas_selection_layer.dart';
import 'package:icarus/widgets/draggable_widgets/ability/placed_ability_widget.dart';
import 'package:icarus/widgets/draggable_widgets/placed_widget_builder.dart';
import 'package:icarus/widgets/draggable_widgets/agents/agent_widget.dart';
import 'package:icarus/widgets/current_line_up_painter.dart';
import 'package:icarus/widgets/line_up_placement_editor.dart';
import 'package:icarus/widgets/line_up_placer.dart';
import 'package:icarus/widgets/lineup_control_buttons.dart';
import 'package:icarus/widgets/press_scale.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';

class _TestActionProvider extends ActionProvider {
  @override
  List<UserAction> build() => [];

  @override
  void addAction(UserAction action) {
    poppedItems = [];
    state = [...state, action];
  }
}

class _FixedMapProvider extends MapProvider {
  @override
  MapState build() => MapState(currentMap: MapValue.bind, isAttack: true);

  @override
  void fromHive(MapValue map, bool isAttack) {}
}

class _AgentDragSource extends StatelessWidget {
  const _AgentDragSource({required this.agent});

  final AgentData agent;

  @override
  Widget build(BuildContext context) {
    return Draggable<AgentData>(
      data: agent,
      feedback: const Material(
        color: Colors.transparent,
        child: SizedBox(width: 40, height: 40),
      ),
      childWhenDragging: const SizedBox(width: 40, height: 40),
      child: const ColoredBox(
        color: Colors.blue,
        child: SizedBox(width: 40, height: 40),
      ),
    );
  }
}

class _AbilityDragSource extends StatelessWidget {
  const _AbilityDragSource({required this.ability});

  final AbilityInfo ability;

  @override
  Widget build(BuildContext context) {
    return Draggable<AbilityInfo>(
      data: ability,
      feedback: const Material(
        color: Colors.transparent,
        child: SizedBox(width: 40, height: 40),
      ),
      childWhenDragging: const SizedBox(width: 40, height: 40),
      child: const ColoredBox(
        color: Colors.green,
        child: SizedBox(width: 40, height: 40),
      ),
    );
  }
}

ProviderContainer _createContainer({List<Override> overrides = const []}) {
  final container = ProviderContainer(
    overrides: [
      actionProvider.overrideWith(_TestActionProvider.new),
      mapProvider.overrideWith(_FixedMapProvider.new),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  return container;
}

LineUpGroup _breachGroup() {
  return LineUpGroup(
    id: 'breach-group',
    agent: PlacedAgent(
      id: 'breach-agent',
      type: AgentType.breach,
      position: const Offset(180, 220),
      isAlly: true,
    ),
    items: [
      LineUpItem(
        id: 'breach-item',
        ability: PlacedAbility(
          id: 'breach-ability',
          data: AgentData.agents[AgentType.breach]!.abilities.first,
          position: const Offset(320, 360),
          isAlly: true,
        ),
      ),
    ],
  );
}

Future<void> _pumpHarness(
  WidgetTester tester, {
  required ProviderContainer container,
  required Widget child,
}) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: ToastificationWrapper(
        child: ShadApp(
          home: Scaffold(body: child),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _pumpLineupCanvas(
  WidgetTester tester, {
  required ProviderContainer container,
  required double width,
  required double height,
}) async {
  CoordinateSystem(playAreaSize: Size(width, height));
  container.read(canvasResizeProvider.notifier).increment();
  await _pumpHarness(
    tester,
    container: container,
    child: SizedBox(
      width: width,
      height: height,
      child: const LineupPositionWidget(),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    CoordinateSystem(playAreaSize: const Size(1920, 1080));
  });

  testWidgets(
      'right-click Add lineup populates ability bar and enters lineup mode',
      (tester) async {
    final container = _createContainer();
    final group = _breachGroup();
    container
        .read(lineUpProvider.notifier)
        .fromHive(LineUpGraph.fromLegacyGroups([group]));

    await _pumpHarness(
      tester,
      container: container,
      child: Center(
        child: AgentWidget(
          lineUpId: group.id,
          id: group.agent.id,
          isAlly: group.agent.isAlly,
          agent: AgentData.agents[group.agent.type]!,
        ),
      ),
    );

    await tester.tapAt(
      tester.getCenter(find.byType(AgentWidget)),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add lineup'));
    await tester.pumpAndSettle();

    expect(container.read(interactionStateProvider),
        InteractionState.lineUpPlacing);
    expect(container.read(abilityBarProvider)?.type, AgentType.breach);
    final placement = container.read(lineUpProvider).placement;
    expect(placement?.pinnedOriginId, group.id);
    expect(placement?.mode, LineUpPlacementMode.fromPinnedOrigin);
  });

  testWidgets('agent quick actions span the width of longer menu rows',
      (tester) async {
    final container = _createContainer();
    final group = _breachGroup();
    container
        .read(lineUpProvider.notifier)
        .fromHive(LineUpGraph.fromLegacyGroups([group]));

    await _pumpHarness(
      tester,
      container: container,
      child: Center(
        child: AgentWidget(
          lineUpId: group.id,
          id: group.agent.id,
          isAlly: group.agent.isAlly,
          agent: AgentData.agents[group.agent.type]!,
        ),
      ),
    );

    await tester.tapAt(
      tester.getCenter(find.byType(AgentWidget)),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    // Every menu item spans the menu, so the first one gives its edges.
    final menuItemRect = tester.getRect(
      find.byType(ShadContextMenuItem).first,
    );
    final abilityButtons = find.byWidgetPredicate(
      (widget) => widget is Draggable<DraggedAbilityData>,
    );
    expect(
      abilityButtons,
      findsNWidgets(AgentData.agents[group.agent.type]!.abilities.length),
    );

    final buttonRects = [
      for (final element in abilityButtons.evaluate())
        tester.getRect(
          find.byElementPredicate((candidate) => candidate == element),
        ),
    ];
    final leadingSpace = buttonRects.first.left - menuItemRect.left;
    final trailingSpace = menuItemRect.right - buttonRects.last.right;
    for (var index = 1; index < buttonRects.length; index++) {
      final gap = buttonRects[index].left - buttonRects[index - 1].right;
      expect(gap, closeTo(4, 0.1));
    }
    // The inset a menu item's highlight has.
    expect(leadingSpace, closeTo(4, 0.1));
    expect(trailingSpace, closeTo(4, 0.1));
    for (final buttonRect in buttonRects) {
      expect(buttonRect.width, closeTo(buttonRects.first.width, 0.1));
      expect(buttonRect.height, 36);
    }
  });

  testWidgets('a press on one ability in the agent menu moves only that button',
      (tester) async {
    final container = _createContainer();
    final group = _breachGroup();
    container
        .read(lineUpProvider.notifier)
        .fromHive(LineUpGraph.fromLegacyGroups([group]));

    await _pumpHarness(
      tester,
      container: container,
      // The press main.dart gives every Shad button, menu items included.
      child: ShadButtonWrapper(
        wrap: pressScaleButton,
        child: Center(
          child: AgentWidget(
            lineUpId: group.id,
            id: group.agent.id,
            isAlly: group.agent.isAlly,
            agent: AgentData.agents[group.agent.type]!,
          ),
        ),
      ),
    );
    await tester.tapAt(
      tester.getCenter(find.byType(AgentWidget)),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    final icons = find.descendant(
      of: find.byWidgetPredicate(
        (widget) => widget is Draggable<DraggedAbilityData>,
      ),
      matching: find.byType(Image),
    );
    List<Rect> painted() => [
          for (var i = 0; i < icons.evaluate().length; i++)
            tester.getRect(icons.at(i)),
        ];
    final rest = painted();

    final press = await tester.startGesture(rest[1].center);
    await tester.pump();
    await tester.pump(Settings.pressDuration);
    final held = painted();
    expect(held[1].width, lessThan(rest[1].width));
    expect([held[0], ...held.skip(2)], [rest[0], ...rest.skip(2)]);

    await press.up();
    await tester.pumpAndSettle();
    expect(painted(), rest);
  });

  testWidgets('pinned origin renders as a non-draggable ringed agent',
      (tester) async {
    final container = _createContainer();
    final group = _breachGroup();
    container
        .read(lineUpProvider.notifier)
        .fromHive(LineUpGraph.fromLegacyGroups([group]));
    container.read(lineUpProvider.notifier).startFromOrigin(group.id);
    container
        .read(interactionStateProvider.notifier)
        .update(InteractionState.lineUpPlacing);

    await _pumpHarness(
      tester,
      container: container,
      child: const SizedBox(
        width: 900,
        height: 600,
        child: Stack(
          children: [
            LineUpOverlay(),
            LineupPositionWidget(),
          ],
        ),
      ),
    );

    expect(container.read(lineUpProvider).placement?.draftAgent, isNull);
    // The overlay's own origin plus the placer's full-opacity copy.
    expect(find.byType(AgentWidget), findsNWidgets(2));
    // The placer's copy is display only. The committed origin underneath is
    // draggable, but the canvas ignores pointers while a lineup is placed.
    expect(
      find.descendant(
        of: find.byType(LineupPositionWidget),
        matching: find.byType(Draggable),
      ),
      findsNothing,
    );
  });

  testWidgets('placing leaves the mode when its pinned end goes',
      (tester) async {
    final container = _createContainer();
    final group = _breachGroup();
    container
        .read(lineUpProvider.notifier)
        .fromHive(LineUpGraph.fromLegacyGroups([group]));
    container.read(lineUpProvider.notifier).startFromOrigin(group.id);
    container
        .read(interactionStateProvider.notifier)
        .update(InteractionState.lineUpPlacing);
    await _pumpHarness(
      tester,
      container: container,
      child: const SizedBox(
        width: 900,
        height: 600,
        child: LineupPositionWidget(),
      ),
    );

    container.read(lineUpProvider.notifier).deleteOrigin(group.id);
    await tester.pump();
    await tester.pump();

    expect(
      container.read(interactionStateProvider),
      InteractionState.navigation,
    );
    expect(container.read(lineUpProvider).placement, isNull);
  });

  testWidgets('new-lineup current agent and ability reposition on resize',
      (tester) async {
    final container = _createContainer();
    container.read(lineUpProvider.notifier).startFresh();
    container.read(lineUpProvider.notifier).setDraftAgent(
          PlacedAgent(
            id: 'current-agent',
            type: AgentType.breach,
            position: const Offset(180, 220),
            isAlly: true,
          ),
        );
    container.read(lineUpProvider.notifier).setDraftAbility(
          PlacedAbility(
            id: 'current-ability',
            data: AgentData.agents[AgentType.breach]!.abilities.first,
            position: const Offset(320, 360),
            isAlly: true,
          ),
        );

    await _pumpLineupCanvas(
      tester,
      container: container,
      width: 900,
      height: 600,
    );

    final initialAgentTopLeft = tester.getTopLeft(find.byType(AgentWidget));
    final initialAbilityTopLeft =
        tester.getTopLeft(find.byType(PlacedAbilityWidget));

    CoordinateSystem(playAreaSize: const Size(1200, 800));
    container.read(canvasResizeProvider.notifier).increment();
    await _pumpHarness(
      tester,
      container: container,
      child: const SizedBox(
        width: 1200,
        height: 800,
        child: LineupPositionWidget(),
      ),
    );

    final resizedAgentTopLeft = tester.getTopLeft(find.byType(AgentWidget));
    final resizedAbilityTopLeft =
        tester.getTopLeft(find.byType(PlacedAbilityWidget));

    expect(resizedAgentTopLeft, isNot(initialAgentTopLeft));
    expect(resizedAbilityTopLeft, isNot(initialAbilityTopLeft));

    final coordinateSystem = CoordinateSystem.instance;
    final expectedAgentTopLeft =
        coordinateSystem.coordinateToScreen(const Offset(180, 220));
    final expectedAbilityTopLeft =
        coordinateSystem.coordinateToScreen(const Offset(320, 360));

    expect(resizedAgentTopLeft.dx, closeTo(expectedAgentTopLeft.dx, 0.001));
    expect(resizedAgentTopLeft.dy, closeTo(expectedAgentTopLeft.dy, 0.001));
    expect(resizedAbilityTopLeft.dx, closeTo(expectedAbilityTopLeft.dx, 0.001));
    expect(resizedAbilityTopLeft.dy, closeTo(expectedAbilityTopLeft.dy, 0.001));
  });

  testWidgets('persistent lineup overlay repositions and rescales on resize',
      (tester) async {
    final container = _createContainer();
    final group = _breachGroup();
    container
        .read(lineUpProvider.notifier)
        .fromHive(LineUpGraph.fromLegacyGroups([group]));

    CoordinateSystem(playAreaSize: const Size(900, 600));
    await _pumpHarness(
      tester,
      container: container,
      child: const SizedBox(
        width: 900,
        height: 600,
        child: LineUpOverlay(),
      ),
    );

    final agentFinder = find.byType(AgentWidget);
    final initialAgentTopLeft = tester.getTopLeft(agentFinder);
    final initialAgentSize = tester.getSize(agentFinder);
    final initialAbilityTopLeft = tester
        .getTopLeft(find.byKey(const ValueKey('lineup-ability-breach-item')));
    final initialAbilitySize = tester
        .getSize(find.byKey(const ValueKey('lineup-ability-breach-item')));

    CoordinateSystem(playAreaSize: const Size(1200, 800));
    container.read(canvasResizeProvider.notifier).increment();
    await tester.pump();

    final resizedAgentTopLeft = tester.getTopLeft(agentFinder);
    final resizedAgentSize = tester.getSize(agentFinder);
    final resizedAbilityTopLeft = tester
        .getTopLeft(find.byKey(const ValueKey('lineup-ability-breach-item')));
    final resizedAbilitySize = tester
        .getSize(find.byKey(const ValueKey('lineup-ability-breach-item')));

    expect(resizedAgentTopLeft, isNot(initialAgentTopLeft));
    expect(resizedAbilityTopLeft, isNot(initialAbilityTopLeft));
    expect(resizedAgentSize, isNot(initialAgentSize));
    expect(resizedAbilitySize, isNot(initialAbilitySize));

    final coordinateSystem = CoordinateSystem.instance;
    final expectedAgentTopLeft =
        coordinateSystem.coordinateToScreen(group.agent.position);
    final expectedAbilityTopLeft = coordinateSystem
        .coordinateToScreen(group.items.single.ability.position);

    expect(resizedAgentTopLeft.dx, closeTo(expectedAgentTopLeft.dx, 0.001));
    expect(resizedAgentTopLeft.dy, closeTo(expectedAgentTopLeft.dy, 0.001));
    expect(resizedAbilityTopLeft.dx, closeTo(expectedAbilityTopLeft.dx, 0.001));
    expect(resizedAbilityTopLeft.dy, closeTo(expectedAbilityTopLeft.dy, 0.001));
  });

  testWidgets('placed lineup ends stay put when dragged', (tester) async {
    final container = _createContainer();
    final group = _breachGroup();
    container
        .read(lineUpProvider.notifier)
        .fromHive(LineUpGraph.fromLegacyGroups([group]));

    CoordinateSystem(playAreaSize: const Size(900, 600));
    await _pumpHarness(
      tester,
      container: container,
      child: const SizedBox(
        width: 900,
        height: 600,
        child: LineUpOverlay(),
      ),
    );

    await tester.drag(find.byType(AgentWidget), const Offset(70, 45));
    await tester.drag(
      find.byKey(const ValueKey('lineup-ability-breach-item')),
      const Offset(-55, 65),
    );
    await tester.pumpAndSettle();

    final state = container.read(lineUpProvider);
    expect(
      state.originById('breach-group')!.agent.position,
      group.agent.position,
    );
    expect(
      state.landingById('breach-item')!.ability.position,
      group.items.single.ability.position,
    );
    expect(container.read(actionProvider), isEmpty);
  });

  testWidgets('edit placement moves an end and Save writes it', (tester) async {
    final container = _createContainer();
    final group = _breachGroup();
    container
        .read(lineUpProvider.notifier)
        .fromHive(LineUpGraph.fromLegacyGroups([group]));

    CoordinateSystem(playAreaSize: const Size(900, 600));
    await _pumpHarness(
      tester,
      container: container,
      // The map pans and zooms under the canvas, so a lineup end's drag only
      // wins the pointer once it has moved.
      child: GestureDetector(
        onScaleUpdate: (_) {},
        child: const SizedBox(
          width: 900,
          height: 600,
          child: Stack(
            children: [
              LineUpOverlay(),
              Positioned.fill(child: LineUpPlacementEditor()),
              Align(
                alignment: Alignment.bottomRight,
                child: LineupControlButtons(),
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tapAt(
      tester.getCenter(find.byType(AgentWidget)),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit placement'));
    await tester.pumpAndSettle();
    expect(
      container.read(interactionStateProvider),
      InteractionState.lineUpEditing,
    );

    final abilityFinder =
        find.byKey(const ValueKey('lineup-ability-drag-breach-item'));
    final initialAbilityTopLeft = tester.getTopLeft(abilityFinder);
    const abilityDelta = Offset(-55, 65);
    // A real drag arrives as many small moves; the end must stay under the
    // pointer through all of them.
    final gesture = await tester.startGesture(
      tester.getCenter(abilityFinder),
      kind: PointerDeviceKind.mouse,
    );
    for (var step = 0; step < 5; step++) {
      await gesture.moveBy(abilityDelta / 5);
      await tester.pump();
    }
    await gesture.up();
    await tester.pump();

    final expectedPosition = CoordinateSystem.instance
        .screenToCoordinate(initialAbilityTopLeft + abilityDelta);
    // The marker follows the drag; the lineup moves only on Save.
    expect(tester.getTopLeft(abilityFinder).dx,
        closeTo(initialAbilityTopLeft.dx + abilityDelta.dx, 0.001));
    expect(tester.getTopLeft(abilityFinder).dy,
        closeTo(initialAbilityTopLeft.dy + abilityDelta.dy, 0.001));
    expect(
      container
          .read(lineUpProvider)
          .landingById('breach-item')!
          .ability
          .position,
      group.items.single.ability.position,
    );

    await tester.tap(find.byKey(const ValueKey('lineup-edit-save')));
    await tester.pumpAndSettle();

    final landing = container.read(lineUpProvider).landingById('breach-item')!;
    expect(landing.ability.position.dx, closeTo(expectedPosition.dx, 0.001));
    expect(landing.ability.position.dy, closeTo(expectedPosition.dy, 0.001));
    expect(
      container.read(interactionStateProvider),
      InteractionState.navigation,
    );
    expect(container.read(lineUpProvider).edit, isNull);
  });

  testWidgets('Alt snaps a lineup end onto a map line in placement editing', (
    tester,
  ) async {
    final ability = _breachGroup().items.single.ability;
    final anchor = CoordinateSystem.virtualToWorld(
      storedAbilityAnchor(
        ability: ability.data.abilityData!,
        mapScale: Maps.mapScale[MapValue.bind]!,
      ),
    );
    final dot = ability.position + anchor;
    // A floor edge a little above the end.
    final edgeY = dot.dy - 40;
    final container = _createContainer(overrides: [
      mapLinesProvider.overrideWith(
        (ref, map) => MapLines([
          (Offset(dot.dx - 200, edgeY), Offset(dot.dx + 200, edgeY)),
        ]),
      ),
    ]);
    container
        .read(lineUpProvider.notifier)
        .fromHive(LineUpGraph.fromLegacyGroups([_breachGroup()]));
    bool forward(KeyEvent event) {
      container.read(snapToMapKeyProvider.notifier).handleKeyEvent(event);
      return false;
    }

    HardwareKeyboard.instance.addHandler(forward);
    addTearDown(() => HardwareKeyboard.instance.removeHandler(forward));
    CoordinateSystem(playAreaSize: const Size(900, 600));
    await _pumpHarness(
      tester,
      container: container,
      child: const SizedBox(
        width: 900,
        height: 600,
        child: CanvasSelectionLayer(
          enabled: true,
          child: Stack(
            children: [
              LineUpOverlay(),
              Positioned.fill(child: LineUpPlacementEditor()),
              Align(
                alignment: Alignment.bottomRight,
                child: LineupControlButtons(),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tapAt(
      tester.getCenter(find.byType(AgentWidget)),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit placement'));
    await tester.pumpAndSettle();

    final end = find.byKey(const ValueKey('lineup-ability-drag-breach-item'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    final gesture = await tester.startGesture(
      tester.getCenter(end),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(0, -20));
    await tester.pump();
    await gesture.moveBy(const Offset(15, -10));
    await tester.pump();
    await gesture.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('lineup-edit-save')));
    await tester.pumpAndSettle();

    final moved = container
            .read(lineUpProvider)
            .landingById('breach-item')!
            .ability
            .position +
        anchor;
    expect(moved.dy, closeTo(edgeY, 0.01));
    expect(
      moved.dx,
      closeTo(
        dot.dx +
            CoordinateSystem.instance
                .screenToCoordinate(
                  const Offset(15, 0),
                )
                .dx,
        0.5,
      ),
    );
  });

  testWidgets('edit placement stacks the ends it moves as the page does',
      (tester) async {
    final container = _createContainer();
    PlacedAgent agent(String id) => PlacedAgent(
          id: id,
          type: AgentType.breach,
          position: const Offset(180, 220),
          isAlly: true,
        );
    // Overlapping landings: whichever is drawn last takes the drag.
    LineUpLanding landing(String id) => LineUpLanding(
          id: id,
          ability: PlacedAbility(
            id: id,
            data: AgentData.agents[AgentType.breach]!.abilities.first,
            position: const Offset(320, 360),
            isAlly: true,
          ),
        );
    container.read(lineUpProvider.notifier).fromHive(LineUpGraph(
          origins: [
            LineUpOrigin(id: 'a', agent: agent('a')),
            LineUpOrigin(id: 'b', agent: agent('b')),
          ],
          landings: [landing('x'), landing('y'), landing('z')],
          links: [
            LineUpLink(id: 's', originId: 'a', landingId: 'x'),
            LineUpLink(id: 't', originId: 'b', landingId: 'x'),
            LineUpLink(id: 'u', originId: 'a', landingId: 'y'),
            LineUpLink(id: 'v', originId: 'b', landingId: 'z'),
          ],
        ));
    container.read(interactionStateProvider.notifier).editLineUpPlacement('s');

    CoordinateSystem(playAreaSize: const Size(900, 600));
    await _pumpHarness(
      tester,
      container: container,
      child: const SizedBox(
        width: 900,
        height: 600,
        child: LineUpPlacementEditor(),
      ),
    );

    final drawn = tester
        .widgetList(find.byWidgetPredicate((widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>)
                .value
                .startsWith('lineup-edit-ability-')))
        .map((widget) => (widget.key! as ValueKey<String>).value);
    expect(drawn, [
      'lineup-edit-ability-x',
      'lineup-edit-ability-y',
      'lineup-edit-ability-z',
    ]);
  });

  testWidgets('opening another page ends a placement edit and says so',
      (tester) async {
    final container = _createContainer();
    final group = _breachGroup();
    container
        .read(lineUpProvider.notifier)
        .fromHive(LineUpGraph.fromLegacyGroups([group]));
    container.read(interactionStateProvider.notifier).editLineUpPlacement(
          container.read(lineUpProvider).links.single.id,
        );

    CoordinateSystem(playAreaSize: const Size(900, 600));
    await _pumpHarness(
      tester,
      container: container,
      child: const SizedBox(
        width: 900,
        height: 600,
        child: Stack(
          children: [
            LineUpOverlay(),
            Positioned.fill(child: LineUpPlacementEditor()),
          ],
        ),
      ),
    );
    await tester.drag(
      find.byKey(const ValueKey('lineup-ability-drag-breach-item')),
      const Offset(-55, 65),
    );
    await tester.pump();

    // A page copied with "+" holds lineups with the same ids.
    container
        .read(lineUpProvider.notifier)
        .fromHive(LineUpGraph.fromLegacyGroups([group]));
    await tester.pumpAndSettle();

    expect(container.read(lineUpProvider).edit, isNull);
    expect(
      container.read(interactionStateProvider),
      InteractionState.navigation,
    );
    expect(
      container
          .read(lineUpProvider)
          .landingById('breach-item')!
          .ability
          .position,
      group.items.single.ability.position,
    );
    expect(
      find.text('The page changed, so the placement edit closed without '
          'saving.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('lineup origin opens its menu on right-click', (tester) async {
    final container = _createContainer();
    final group = _breachGroup();
    container
        .read(lineUpProvider.notifier)
        .fromHive(LineUpGraph.fromLegacyGroups([group]));

    CoordinateSystem(playAreaSize: const Size(900, 600));
    await _pumpHarness(
      tester,
      container: container,
      child: const SizedBox(
        width: 900,
        height: 600,
        child: LineUpOverlay(),
      ),
    );

    await tester.tapAt(
      tester.getCenter(find.byType(AgentWidget)),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add lineup'));
    await tester.pumpAndSettle();

    final placement = container.read(lineUpProvider).placement;
    expect(placement?.pinnedOriginId, group.id);
    expect(placement?.mode, LineUpPlacementMode.fromPinnedOrigin);
    expect(
      container.read(lineUpProvider).originById('breach-group')!.agent.position,
      group.agent.position,
    );
  });

  testWidgets('defense placement edits persist canonical marker positions',
      (tester) async {
    final container = _createContainer();
    final group = _breachGroup();
    container
        .read(lineUpProvider.notifier)
        .fromHive(LineUpGraph.fromLegacyGroups([group]));
    container.read(mapProvider.notifier).switchSide();
    container.read(interactionStateProvider.notifier).editLineUpPlacement(
          container.read(lineUpProvider).links.single.id,
        );

    CoordinateSystem(playAreaSize: const Size(900, 600));
    await _pumpHarness(
      tester,
      container: container,
      child: const SizedBox(
        width: 900,
        height: 600,
        child: Stack(
          children: [
            LineUpOverlay(),
            Positioned.fill(child: LineUpPlacementEditor()),
          ],
        ),
      ),
    );

    final coordinateSystem = CoordinateSystem.instance;
    final settings = container.read(strategySettingsProvider);
    final mapScale = Maps.mapScale[MapValue.bind]!;
    final abilityFinder =
        find.byKey(const ValueKey('lineup-ability-drag-breach-item'));
    final initialAbilityTopLeft = tester.getTopLeft(abilityFinder);
    const abilityDelta = Offset(-55, 65);
    await tester.drag(abilityFinder, abilityDelta);
    await tester.pump();

    final agentFinder =
        find.byKey(const ValueKey('lineup-agent-drag-breach-group'));
    final initialAgentTopLeft = tester.getTopLeft(agentFinder);
    const agentDelta = Offset(70, 45);
    await tester.drag(agentFinder, agentDelta);
    await tester.pump();

    container.read(lineUpProvider.notifier).saveEdit();
    container
        .read(interactionStateProvider.notifier)
        .update(InteractionState.navigation);
    await tester.pump();

    final landing = container.read(lineUpProvider).landingById('breach-item')!;
    final expectedAbilityPosition =
        storedAbilityPositionForRenderedScreenPosition(
      ability: group.items.single.ability.data.abilityData!,
      coordinateSystem: coordinateSystem,
      renderedScreenPosition: initialAbilityTopLeft + abilityDelta,
      mapScale: mapScale,
      abilitySize: settings.abilitySize,
      isAttack: false,
    );
    expect(
      landing.ability.position.dx,
      closeTo(expectedAbilityPosition.dx, 0.001),
    );
    expect(
      landing.ability.position.dy,
      closeTo(expectedAbilityPosition.dy, 0.001),
    );

    final origin = container.read(lineUpProvider).originById('breach-group')!;
    final expectedAgentPosition = storedAgentPositionForRenderedScreenPosition(
      coordinateSystem: coordinateSystem,
      renderedScreenPosition: initialAgentTopLeft + agentDelta,
      agentSize: settings.agentSize,
      isAttack: false,
    );
    expect(origin.agent.position.dx, closeTo(expectedAgentPosition.dx, 0.001));
    expect(origin.agent.position.dy, closeTo(expectedAgentPosition.dy, 0.001));

    container.read(mapProvider.notifier).switchSide();
    await tester.pump();

    // Back on the page, the saved markers sit where the edit left them.
    final placedAgent = find.byKey(const ValueKey('lineup-agent-breach-group'));
    final placedAbility =
        find.byKey(const ValueKey('lineup-ability-breach-item'));

    final attackAgentTopLeft = screenPositionForWidget(
      widget: origin.agent,
      coordinateSystem: coordinateSystem,
      agentSize: settings.agentSize,
      isAttack: true,
    );
    final attackAbilityTopLeft = screenPositionForWidget(
      widget: landing.ability,
      coordinateSystem: coordinateSystem,
      mapScale: mapScale,
      abilitySize: settings.abilitySize,
      isAttack: true,
    );
    expect(
      tester.getTopLeft(placedAgent).dx,
      closeTo(attackAgentTopLeft.dx, 0.001),
    );
    expect(
      tester.getTopLeft(placedAgent).dy,
      closeTo(attackAgentTopLeft.dy, 0.001),
    );
    expect(
      tester.getTopLeft(placedAbility).dx,
      closeTo(attackAbilityTopLeft.dx, 0.001),
    );
    expect(
      tester.getTopLeft(placedAbility).dy,
      closeTo(attackAbilityTopLeft.dy, 0.001),
    );
  });

  testWidgets('pinned origin rejects dragging any agent', (tester) async {
    final container = _createContainer();
    final group = _breachGroup();
    container
        .read(lineUpProvider.notifier)
        .fromHive(LineUpGraph.fromLegacyGroups([group]));
    container.read(lineUpProvider.notifier).startFromOrigin(group.id);
    container
        .read(interactionStateProvider.notifier)
        .update(InteractionState.lineUpPlacing);

    await _pumpHarness(
      tester,
      container: container,
      child: Stack(
        children: [
          const SizedBox(
            width: 760,
            height: 600,
            child: LineupPositionWidget(),
          ),
          Positioned(
            left: 20,
            top: 20,
            child: _AgentDragSource(
              agent: AgentData.agents[AgentType.sova]!,
            ),
          ),
        ],
      ),
    );

    final source = tester.getCenter(find.byType(_AgentDragSource));
    final target = tester.getCenter(find.byType(LineupPositionWidget));
    await tester.dragFrom(source, target - source);
    await tester.pumpAndSettle();

    final placement = container.read(lineUpProvider).placement;
    expect(placement?.pinnedOriginId, group.id);
    expect(placement?.draftAgent, isNull);
    expect(
      find.text('The origin is pinned. Drag an ability instead.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('pinned origin accepts matching ability drops', (tester) async {
    final container = _createContainer();
    final group = _breachGroup();
    container
        .read(lineUpProvider.notifier)
        .fromHive(LineUpGraph.fromLegacyGroups([group]));
    container.read(lineUpProvider.notifier).startFromOrigin(group.id);
    container
        .read(abilityBarProvider.notifier)
        .updateData(AgentData.agents[AgentType.breach]!);
    container
        .read(interactionStateProvider.notifier)
        .update(InteractionState.lineUpPlacing);

    await _pumpHarness(
      tester,
      container: container,
      child: Stack(
        children: [
          const SizedBox(
            width: 760,
            height: 600,
            child: LineupPositionWidget(),
          ),
          Positioned(
            left: 20,
            top: 20,
            child: _AbilityDragSource(
              ability: AgentData.agents[AgentType.breach]!.abilities.first,
            ),
          ),
        ],
      ),
    );

    final source = tester.getCenter(find.byType(_AbilityDragSource));
    final target = tester.getCenter(find.byType(LineupPositionWidget));
    await tester.dragFrom(source, target - source);
    await tester.pumpAndSettle();

    final draftAbility = container.read(lineUpProvider).placement?.draftAbility;
    expect(draftAbility, isNotNull);
    expect(draftAbility!.data.type, AgentType.breach);
    expect(container.read(lineUpProvider).placement?.isComplete, isTrue);
  });

  testWidgets('repositioning a draft end publishes its hover while dragging',
      (tester) async {
    final container = _createContainer();
    container.read(lineUpProvider.notifier).startFresh();
    container.read(lineUpProvider.notifier).setDraftAgent(
          PlacedAgent(
            id: 'current-agent',
            type: AgentType.breach,
            position: const Offset(180, 220),
            isAlly: true,
          ),
        );
    container.read(lineUpProvider.notifier).setDraftAbility(
          PlacedAbility(
            id: 'current-ability',
            data: AgentData.agents[AgentType.breach]!.abilities.first,
            position: const Offset(320, 360),
            isAlly: true,
          ),
        );
    container
        .read(interactionStateProvider.notifier)
        .update(InteractionState.lineUpPlacing);

    await _pumpLineupCanvas(
      tester,
      container: container,
      width: 900,
      height: 600,
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(AgentWidget)),
    );
    await tester.pump();
    for (var step = 0; step < 4; step++) {
      await gesture.moveBy(const Offset(30, -15));
      await tester.pump();
    }

    final hover = container.read(lineUpDragHoverProvider);
    expect(hover, isNotNull);
    expect(hover!.end, LineUpEnd.origin);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(container.read(lineUpDragHoverProvider), isNull);
    expect(
      container.read(lineUpProvider).placement?.draftAgent?.position,
      isNot(const Offset(180, 220)),
    );
  });

  test('leaving lineup mode clears the ability bar', () {
    final container = _createContainer();
    final group = _breachGroup();
    container
        .read(lineUpProvider.notifier)
        .fromHive(LineUpGraph.fromLegacyGroups([group]));
    container
        .read(abilityBarProvider.notifier)
        .updateData(AgentData.agents[AgentType.breach]!);
    container.read(lineUpProvider.notifier).startFromOrigin(group.id);
    container
        .read(interactionStateProvider.notifier)
        .update(InteractionState.lineUpPlacing);

    container
        .read(interactionStateProvider.notifier)
        .update(InteractionState.navigation);

    expect(container.read(abilityBarProvider), isNull);
    expect(container.read(lineUpProvider).placement, isNull);
  });
}
