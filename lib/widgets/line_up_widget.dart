import 'package:icarus/widgets/context_menu_region.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_widget_factory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/abilities.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/widgets/canvas_draggable.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_visibility_context_menu.dart';
import 'package:icarus/widgets/draggable_widgets/agents/agent_widget.dart';
import 'package:icarus/widgets/editor_operation_scope.dart';

const double _pinnedRingGap = 3;
const double _pinnedRingStroke = 2;

class LineUpOriginAgentWidget extends ConsumerWidget {
  LineUpOriginAgentWidget({
    Key? key,
    required this.origin,
    this.interactive = true,
    this.forcedAgentSize,
    this.onMove,
    this.onMoveEnd,
  }) : super(key: key ?? ValueKey('lineup-agent-widget-${origin.id}'));

  final LineUpOrigin origin;

  /// False for the full-opacity copy the placer draws over the dimmed map
  /// while this origin is pinned (the real one underneath keeps the hitbox),
  /// and during a page transition.
  final bool interactive;

  /// Set during a page transition, between the two pages' marker sizes.
  final double? forcedAgentSize;

  /// Set only while placement editing moves this origin: the marker follows
  /// the pointer itself, with no drag image, and reports each move. Placed
  /// lineups stay where they are otherwise.
  final ValueChanged<DragUpdateDetails>? onMove;

  final VoidCallback? onMoveEnd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coordinateSystem = CoordinateSystem.instance;
    final agentSize =
        forcedAgentSize ?? ref.watch(strategySettingsProvider).agentSize;
    final isAttack = ref.watch(mapProvider.select((state) => state.isAttack));
    final agentScreen = screenPositionForWidget(
      widget: origin.agent,
      coordinateSystem: coordinateSystem,
      agentSize: agentSize,
      isAttack: isAttack,
    );
    final isPinned = ref.watch(
      lineUpProvider.select(
        (state) => state.placement?.pinnedOriginId == origin.id,
      ),
    );

    Widget marker = _PinnedEnd(
      isPinned: isPinned,
      child: AgentWidget(
        lineUpId: origin.id,
        agent: AgentData.agents[origin.agent.type]!,
        isAlly: origin.agent.isAlly,
        weapon: origin.agent.weapon,
        id: origin.agent.id,
        isInteractive: interactive,
        forcedAgentSize: forcedAgentSize,
      ),
    );
    final canEdit = ref.watch(
      currentStrategyCapabilitiesProvider.select(
        (capabilities) => capabilities.canEditPages,
      ),
    );
    final moving = canEdit && onMove != null;
    if (moving) {
      marker = _MovableEnd(
        key: ValueKey('lineup-agent-drag-${origin.id}'),
        dot: origin.agent.position +
            CoordinateSystem.virtualToWorld(storedAgentAnchor),
        onMove: onMove!,
        onMoveEnd: onMoveEnd,
        child: marker,
      );
    }

    return Positioned(
      key: ValueKey('lineup-agent-${origin.id}'),
      left: agentScreen.dx,
      top: agentScreen.dy,
      child: IgnorePointer(
        ignoring: !interactive && !moving,
        child: marker,
      ),
    );
  }
}

class LineUpLandingAbilityWidget extends ConsumerWidget {
  LineUpLandingAbilityWidget({
    Key? key,
    required this.landing,
    this.interactive = true,
    this.forcedAbilitySize,
    this.onMove,
    this.onMoveEnd,
  }) : super(key: key ?? ValueKey('lineup-ability-widget-${landing.id}'));

  final LineUpLanding landing;

  /// False for the full-opacity copy the placer draws over the dimmed map
  /// while this landing is pinned (the real one underneath keeps the hitbox),
  /// and during a page transition.
  final bool interactive;

  /// Set during a page transition, between the two pages' marker sizes.
  final double? forcedAbilitySize;

  /// Set only while placement editing moves this landing: the marker follows
  /// the pointer itself, with no drag image, and reports each move. Placed
  /// lineups stay where they are otherwise.
  final ValueChanged<DragUpdateDetails>? onMove;

  final VoidCallback? onMoveEnd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coordinateSystem = CoordinateSystem.instance;
    final currentMap = ref.watch(
      mapProvider.select((state) => state.currentMap),
    );
    final isAttack = ref.watch(mapProvider.select((state) => state.isAttack));
    final mapScale = Maps.mapScale[currentMap] ?? 1.0;
    final abilitySize =
        forcedAbilitySize ?? ref.watch(strategySettingsProvider).abilitySize;
    final ability = landing.ability;
    final abilityScreen = screenPositionForWidget(
      widget: ability,
      coordinateSystem: coordinateSystem,
      mapScale: mapScale,
      abilitySize: abilitySize,
      isAttack: isAttack,
    );
    final displayRotation = coordinateSystem.rotationForSide(
      ability.rotation,
      isAttack: isAttack,
    );
    final shouldRotate = isRotatable(ability.data.abilityData!);
    final ContextMenuItemsBuilder? contextMenuItems = interactive
        ? (context) =>
            buildAbilityContextMenuItems(
              ref,
              ability,
              landingId: landing.id,
              context: context,
            ) ??
            const []
        : null;
    final isPinned = ref.watch(
      lineUpProvider.select(
        (state) => state.placement?.pinnedLandingId == landing.id,
      ),
    );
    Widget buildAbility({required bool isFeedback}) {
      final art = ability.data.abilityData!.createWidget(
        id: null,
        isAlly: ability.isAlly,
        mapScale: mapScale,
        landingId: landing.id,
        // Landings can't be turned yet, so a plain icon stays upright.
        rotation:
            turnsGlyph(ability.data.abilityData!) ? null : displayRotation,
        length: ability.length,
        armLengthsMeters: ability.armLengthsMeters,
        visualState: ability.visualState,
        watchMouse: interactive && !isFeedback,
        contextMenuItems: isFeedback ? null : contextMenuItems,
        forcedAbilitySize: forcedAbilitySize,
      );
      final outlined = EditorItemOutline(child: art);
      if (!shouldRotate) return outlined;
      return Transform.rotate(
        angle: displayRotation,
        alignment: Alignment.topLeft,
        origin: ability.data.abilityData!
            .getAnchorPoint(mapScale: mapScale, abilitySize: abilitySize)
            .scale(coordinateSystem.scaleFactor, coordinateSystem.scaleFactor),
        child: outlined,
      );
    }

    Widget marker = _PinnedEnd(
      isPinned: isPinned,
      child: buildAbility(isFeedback: false),
    );
    final canEdit = ref.watch(
      currentStrategyCapabilitiesProvider.select(
        (capabilities) => capabilities.canEditPages,
      ),
    );
    final moving = canEdit && onMove != null;
    if (moving) {
      marker = _MovableEnd(
        key: ValueKey('lineup-ability-drag-${landing.id}'),
        dot: ability.position +
            CoordinateSystem.virtualToWorld(
              storedAbilityAnchor(
                ability: ability.data.abilityData!,
                mapScale: mapScale,
              ),
            ),
        onMove: onMove!,
        onMoveEnd: onMoveEnd,
        // The ability art has transparent gaps; the whole box takes the drag.
        child: ColoredBox(color: Colors.transparent, child: marker),
      );
    }

    return Positioned(
      key: ValueKey('lineup-ability-${landing.id}'),
      left: abilityScreen.dx,
      top: abilityScreen.dy,
      child: IgnorePointer(
        ignoring: !interactive && !moving,
        child: marker,
      ),
    );
  }
}

/// What a lineup end being moved in placement editing carries. Nothing on
/// the canvas accepts it (the delete area takes placed widgets), so dropping
/// it only ends the move.
class _MovingLineUpEnd {
  const _MovingLineUpEnd();
}

/// A lineup end that moves with the pointer while placement editing is on.
/// The marker itself is redrawn at each new position, so there is no drag
/// image, and the lines into it follow live.
class _MovableEnd extends StatelessWidget {
  const _MovableEnd({
    super.key,
    required this.dot,
    required this.onMove,
    required this.onMoveEnd,
    required this.child,
  });

  /// See [CanvasDraggable.dot].
  final Offset dot;

  final ValueChanged<DragUpdateDetails> onMove;
  final VoidCallback? onMoveEnd;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: CanvasDraggable<_MovingLineUpEnd>(
        dot: dot,
        maxSimultaneousDrags: itemDragLimit(context),
        data: const _MovingLineUpEnd(),
        feedback: const SizedBox.shrink(),
        onDragUpdate: onMove,
        onDragEnd: (_) => onMoveEnd?.call(),
        child: child,
      ),
    );
  }
}

class _PinnedEnd extends StatelessWidget {
  const _PinnedEnd({required this.isPinned, required this.child});

  final bool isPinned;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;
    // The tree shape stays the same whatever the state, so the child keeps its
    // element (and its registered hitbox) when a pin comes and goes.
    const inset = _pinnedRingGap + _pinnedRingStroke;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        if (isPinned)
          Positioned.fill(
            left: -inset,
            top: -inset,
            right: -inset,
            bottom: -inset,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(3 + inset),
                  border: Border.all(
                    color: theme.primary,
                    width: _pinnedRingStroke,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
