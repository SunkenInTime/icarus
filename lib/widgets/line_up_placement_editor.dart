import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/canvas_selection_provider.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/widgets/canvas_selection_layer.dart';
import 'package:icarus/widgets/line_up_line_painter.dart';
import 'package:icarus/widgets/line_up_placer.dart';
import 'package:icarus/widgets/line_up_widget.dart';
import 'package:icarus/widgets/editor_operation_scope.dart';

/// The one thing to do next while editing placement. Empty once something
/// has moved: the pill would cover what is being dragged, and Save is lit.
String lineUpEditStatus(AppLocalizations l10n, LineUpState state) {
  final edit = state.edit;
  if (edit == null || state.editMovesAnything) return '';
  final agentType = edit.originIds
      .map((id) => state.originById(id)?.agent.type)
      .nonNulls
      .firstOrNull;
  final agentName = switch (AgentData.agents[agentType]?.name) {
    final name? => l10n.gameName(name),
    null => null,
  };
  final count = edit.linkIds.length;
  if (count == 1) {
    return agentName == null
        ? l10n.lineupEditStatusOneUnknownAgent
        : l10n.lineupEditStatusOne(agentName);
  }
  return agentName == null
      ? l10n.lineupEditStatusSharedSpotUnknownAgent(count)
      : l10n.lineupEditStatusSharedSpot(agentName, count);
}

/// Placement editing: the lineups being moved, drawn over the dimmed page at
/// their draft positions. Each origin and landing follows the pointer with
/// its lines; Save in LineupControlButtons writes the move.
class LineUpPlacementEditor extends ConsumerStatefulWidget {
  const LineUpPlacementEditor({super.key});

  @override
  ConsumerState<LineUpPlacementEditor> createState() =>
      _LineUpPlacementEditorState();
}

class _LineUpPlacementEditorState extends ConsumerState<LineUpPlacementEditor> {
  /// The drag under way: how far the pointer has moved in window pixels,
  /// and the end's top-left in this layer's pixels and its stored position
  /// where the drag began.
  ({Offset moved, Offset topLeft, Offset position})? _drag;

  /// Where the drag puts the end's top-left, keeping the point that was
  /// grabbed under the pointer. The movement adds up the updates' deltas:
  /// the first update reports where the pointer went down, not where it is.
  Offset _draggedTopLeft(
    DragUpdateDetails details, {
    required Offset topLeft,
    required Offset position,
  }) {
    final box = context.findRenderObject() as RenderBox;
    final drag = _drag = (
      moved: (_drag?.moved ?? Offset.zero) + details.delta,
      topLeft: _drag?.topLeft ?? topLeft,
      position: _drag?.position ?? position,
    );
    // The map can be zoomed and panned, so the movement is converted to this
    // layer's pixels as a whole.
    return drag.topLeft +
        (box.globalToLocal(drag.moved) - box.globalToLocal(Offset.zero));
  }

  void _leave() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(interactionStateProvider.notifier)
          .update(InteractionState.navigation);
    });
  }

  @override
  Widget build(BuildContext context) {
    final coordinateSystem = CoordinateSystem.instance;
    final state = ref.watch(lineUpProvider);
    final edit = state.edit;
    // The page's lineups were replaced (another page opened) and the edit
    // went with them.
    if (edit == null) {
      _leave();
      return const SizedBox.shrink();
    }
    final settings = ref.watch(strategySettingsProvider);
    final currentMap = ref.watch(mapProvider.select((s) => s.currentMap));
    final isAttack = ref.watch(mapProvider.select((s) => s.isAttack));
    final mapScale = Maps.mapScale[currentMap] ?? 1.0;
    final notifier = ref.read(lineUpProvider.notifier);

    // Dragged ends sit at their drafts; the rest wherever the page has them.
    // Drawn in the page's order, so overlapping ends stack as on the canvas.
    final origins = [
      for (final origin in state.origins)
        if (edit.originIds.contains(origin.id))
          edit.movedOrigins[origin.id] == null
              ? origin
              : origin.copyWith(
                  agent: origin.agent.copyWith(
                    position: edit.movedOrigins[origin.id],
                  ),
                ),
    ];
    final landings = [
      for (final landing in state.landings)
        if (edit.landingIds.contains(landing.id))
          edit.movedLandings[landing.id] == null
              ? landing
              : landing.copyWith(
                  ability: landing.ability.copyWith(
                    position: edit.movedLandings[landing.id],
                  ),
                ),
    ];
    final draft = LineUpState(
      origins: origins,
      landings: landings,
      links: [
        for (final link in state.links)
          if (edit.linkIds.contains(link.id)) link,
      ],
    );
    // A teammate or an undo removed every lineup being moved.
    if (draft.links.isEmpty) {
      _leave();
      return const SizedBox.shrink();
    }

    /// Ends the move of an end, its dot [anchor] from where it was dropped,
    /// [moved], by putting it with [moveTo] where it lands.
    void endMove({
      required Offset? moved,
      required Offset anchor,
      required void Function(Offset) moveTo,
    }) {
      final start = _drag?.position;
      _drag = null;
      if (moved == null) return;
      if (coordinateSystem.isAnchorOutOfBounds(moved, anchor)) {
        // Dropped off the map: the end goes back to where the drag began.
        if (start != null) moveTo(start);
        return;
      }
      final landed = coordinateSystem.anchoredDrop(
        moved,
        anchor,
        CanvasSelectionLayer.viewOf(context),
        isAttack: isAttack,
      );
      if (landed != moved) moveTo(landed);
    }

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: LinePainter(
                  resizeCounter: ref.watch(lineUpCanvasResizeProvider),
                  hoveredLineUpTarget: null,
                  lineUpState: draft,
                  coordinateSystem: coordinateSystem,
                  abilitySize: settings.abilitySize,
                  agentSize: coordinateSystem.scale(settings.agentSize),
                  mapScale: mapScale,
                  isAttack: isAttack,
                  color: Settings.accentInk,
                ),
              ),
            ),
          ),
        ),
        for (final origin in origins)
          EditorEntityLayer(
            key: ValueKey('lineup-edit-outline-${origin.id}'),
            // A teammate editing this end too sees it outlined.
            id: origin.id,
            selectionId: originEndId(origin.id),
            kind: SelectableKind.lineupEnd,
            child: LineUpOriginAgentWidget(
              key: ValueKey('lineup-edit-agent-${origin.id}'),
              origin: origin,
              interactive: false,
              onMove: (details) {
                final topLeft = _draggedTopLeft(
                  details,
                  topLeft: screenPositionForWidget(
                    widget: origin.agent,
                    coordinateSystem: coordinateSystem,
                    agentSize: settings.agentSize,
                    isAttack: isAttack,
                  ),
                  position: origin.agent.position,
                );
                notifier.moveEditedOrigin(
                  origin.id,
                  storedAgentPositionForRenderedScreenPosition(
                    coordinateSystem: coordinateSystem,
                    renderedScreenPosition: topLeft,
                    agentSize: settings.agentSize,
                    isAttack: isAttack,
                  ),
                );
              },
              onMoveEnd: () => endMove(
                moved: ref.read(lineUpProvider).edit?.movedOrigins[origin.id],
                anchor: storedAgentAnchor,
                moveTo: (to) => notifier.moveEditedOrigin(origin.id, to),
              ),
            ),
          ),
        for (final landing in landings)
          EditorEntityLayer(
            key: ValueKey('lineup-edit-outline-${landing.id}'),
            // A teammate editing this end too sees it outlined.
            id: landing.id,
            selectionId: landingEndId(landing.id),
            kind: SelectableKind.lineupEnd,
            child: LineUpLandingAbilityWidget(
              key: ValueKey('lineup-edit-ability-${landing.id}'),
              landing: landing,
              interactive: false,
              onMove: (details) {
                final abilityData = landing.ability.data.abilityData!;
                final topLeft = _draggedTopLeft(
                  details,
                  topLeft: screenPositionForWidget(
                    widget: landing.ability,
                    coordinateSystem: coordinateSystem,
                    mapScale: mapScale,
                    abilitySize: settings.abilitySize,
                    isAttack: isAttack,
                  ),
                  position: landing.ability.position,
                );
                notifier.moveEditedLanding(
                  landing.id,
                  storedAbilityPositionForRenderedScreenPosition(
                    ability: abilityData,
                    coordinateSystem: coordinateSystem,
                    renderedScreenPosition: topLeft,
                    mapScale: mapScale,
                    abilitySize: settings.abilitySize,
                    isAttack: isAttack,
                  ),
                );
              },
              onMoveEnd: () => endMove(
                moved: ref.read(lineUpProvider).edit?.movedLandings[landing.id],
                anchor: storedAbilityAnchor(
                  ability: landing.ability.data.abilityData!,
                  mapScale: mapScale,
                ),
                moveTo: (to) => notifier.moveEditedLanding(landing.id, to),
              ),
            ),
          ),
        if (lineUpEditStatus(context.l10n, state) case final status
            when status.isNotEmpty)
          LineUpStatusPill(
            key: const ValueKey('lineup-edit-status'),
            text: status,
          ),
      ],
    );
  }
}
