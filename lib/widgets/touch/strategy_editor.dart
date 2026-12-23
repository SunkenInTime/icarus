import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/interactive_map.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/canvas_selection_provider.dart';
import 'package:icarus/providers/hovered_delete_target_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/pen_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart'
    hide PageTransitionState;
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/team_provider.dart';
import 'package:icarus/providers/text_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/widgets/canvas_paste.dart';
import 'package:icarus/widgets/cloud_sync_button.dart';
import 'package:icarus/widgets/editor_input_gate.dart';
import 'package:icarus/widgets/editor_toolbar.dart';
import 'package:icarus/widgets/press_scale.dart';
import 'package:icarus/widgets/rotate_helpers.dart';
import 'package:icarus/widgets/sidebar_widgets/ability_bar.dart';
import 'package:icarus/widgets/store_page_loading.dart';
import 'package:icarus/widgets/strategy_edit_boundary.dart';
import 'package:icarus/widgets/strategy_save_icon_button.dart';
import 'package:icarus/widgets/strategy_presence.dart';
import 'package:icarus/widgets/touch/canvas.dart';
import 'package:icarus/widgets/touch/pages.dart';
import 'package:icarus/widgets/touch/placement.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

part 'tools.dart';

const _theme = Settings.tacticalVioletTheme;

enum _Panel { agents, draw, tools, pages }

class TouchStrategyEditor extends ConsumerStatefulWidget {
  const TouchStrategyEditor(
      {super.key, required this.onLeave, this.backTooltip});
  final VoidCallback onLeave;
  final String? backTooltip;

  @override
  ConsumerState<TouchStrategyEditor> createState() =>
      _TouchStrategyEditorState();
}

class _TouchStrategyEditorState extends ConsumerState<TouchStrategyEditor> {
  final _fingers = <int>{};
  final _holding = ValueNotifier(false);
  @override
  void dispose() {
    _holding.dispose();
    super.dispose();
  }

  Widget _controls(Widget child) => ValueListenableBuilder(
        valueListenable: _holding,
        child: child,
        builder: (_, held, child) =>
            AbsorbPointer(absorbing: held, child: child),
      );

  void _release(PointerEvent event) {
    _fingers.remove(event.pointer);
    _holding.value = _fingers.isNotEmpty;
  }

  _Panel _panel = _Panel.agents;
  TouchTool _tool = TouchTool.select;

  AgentData? _kit;
  TouchPlacement? _pending;
  final _agents = AgentData.agents.values.toList()
    ..sort((a, b) => a.name.compareTo(b.name));

  void _open(_Panel panel) {
    ref.read(canvasSelectionProvider.notifier).clear();
    setState(() {
      _panel = panel;
      _tool = panel == _Panel.draw ? TouchTool.draw : TouchTool.select;
      _pending = null;
    });
  }

  void _arm(TouchPlacement? next) {
    ref.read(canvasSelectionProvider.notifier).clear();
    setState(() {
      _pending = next;
      if (next is AgentPlacement) _kit = next.agent;
    });
  }

  void _select(SelectedItem? item) {
    ref.read(canvasSelectionProvider.notifier).select([if (item != null) item]);
    setState(() {
      _pending = null;
      if (item == null) return;
      if (item.kind == SelectableKind.agent) {
        final agent =
            ref.read(agentProvider).firstWhere((a) => a.id == item.id);
        _kit = AgentData.agents[agent.type];
        ref.read(teamProvider.notifier).isAlly(agent.isAlly);
      } else if (item.kind == SelectableKind.ability) {
        final ability =
            ref.read(abilityProvider).firstWhere((a) => a.id == item.id);
        _kit = AgentData.agents[ability.data.type];
        ref.read(teamProvider.notifier).isAlly(ability.isAlly);
      }
      if (_panel == _Panel.pages) return;
      _panel = switch (item.kind) {
        SelectableKind.agent || SelectableKind.ability => _Panel.agents,
        _ => _Panel.tools,
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    ref.listen(strategyPageSessionProvider.select((s) => s.activePageId),
        (_, __) {
      setState(() {
        _pending = null;
        _kit = null;
      });
    });
    final selected = ref.watch(canvasSelectionProvider).firstOrNull;
    final map = ref.watch(mapProvider.select((s) => s.currentMap));
    final size = MediaQuery.sizeOf(context);
    final beside = size.width > size.height;
    final source = ref.watch(strategyProvider.select((s) => s.source));
    const style = EditorToolbarButtonStyle(size: 44, iconSize: 20);
    final history = ref.watch(actionProvider);
    final actions = ref.read(actionProvider.notifier);
    final tabs = [
      (LucideIcons.users, l.sidebarAgentsTitle),
      (LucideIcons.pencil, l.shortcutDraw),
      (LucideIcons.shapes, l.sidebarToolsTitle),
      (LucideIcons.layers, l.touchPages),
    ];
    final dock = DecoratedBox(
        decoration: BoxDecoration(
          color: _theme.card,
          border: Border(
              top: BorderSide(color: _theme.border),
              left: BorderSide(color: _theme.border)),
        ),
        child: Column(children: [
          Expanded(
              child: IndexedStack(
                  index: _panel.index,
                  sizing: StackFit.expand,
                  children: [
                StrategyEditBoundary(child: _roster(selected)),
                StrategyEditBoundary(
                    child: _DrawPanel(
                        tool: _tool,
                        onTool: (v) => v == TouchTool.select
                            ? _open(_Panel.agents)
                            : setState(() => _tool = v))),
                StrategyEditBoundary(
                    child: _ToolsPanel(
                        onArm: _arm,
                        pending: _pending,
                        selected: selected,
                        actions: _actions(selected))),
                Column(children: [
                  if (selected != null && _panel == _Panel.pages)
                    StrategyEditBoundary(
                        child: _ContextRow(
                            label: l.touchMove, actions: _actions(selected))),
                  const Expanded(child: TouchPages()),
                ]),
              ])),
          Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
              child: Row(children: [
                for (final (i, tab) in tabs.indexed)
                  Expanded(
                      child: _Button(
                    label: tab.$2,
                    active: _panel.index == i,
                    onTap: () => _open(_Panel.values[i]),
                    child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(tab.$1, size: 20),
                          Text(tab.$2,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.w600)),
                        ]),
                  )),
              ])),
        ]));
    final header = SizedBox(
        height: 48,
        child: Row(children: [
          _icon(
              widget.backTooltip ?? l.touchViewerLibrary,
              widget.backTooltip == null
                  ? LucideIcons.house
                  : LucideIcons.chevronLeft,
              widget.onLeave),
          const Expanded(child: TouchStrategyTitle()),
          if (source == StrategySource.cloud)
            const CloudSyncButton(style: style)
          else if (source == StrategySource.local)
            const AutoSaveButton(style: style),
          StrategyEditBoundary(
              child: Row(children: [
            _icon(l.shortcutUndo, LucideIcons.undo2,
                history.isEmpty ? null : actions.undoAction),
            _icon(l.shortcutRedo, LucideIcons.redo2,
                actions.poppedItems.isEmpty ? null : actions.redoAction),
          ])),
        ]));
    return Scaffold(
        resizeToAvoidBottomInset: false,
        body: SafeArea(child: CanvasPaste(
            child: EditorInputGate(child: LayoutBuilder(builder: (context, c) {
          final art = Maps.mapViewBox[map]!;
          final fit = (c.maxWidth - 12) * art.height / art.width;
          final available = math.max(0.0, c.maxHeight - 48);
          final idealDock = (c.maxWidth / 8).clamp(44.0, 56.0) * 4 + 150;
          final dockExtent = beside
              ? math
                  .min(420.0, math.max(360.0, c.maxWidth - c.maxHeight * 1.2))
                  .clamp(0.0, c.maxWidth * .52)
              : math
                  .max(math.min(idealDock, available * .535), available - fit)
                  .clamp(0.0, available * .56);
          return Flex(
              direction: beside ? Axis.horizontal : Axis.vertical,
              children: [
                Expanded(
                    child: Column(children: [
                  _controls(header),
                  Expanded(
                      child: Stack(fit: StackFit.expand, children: [
                    Center(child: LayoutBuilder(builder: (context, bounds) {
                      final height = math.min(bounds.maxHeight,
                          (bounds.maxWidth - 12) * art.height / art.width);
                      return SizedBox(
                          height: math.max(1, height),
                          child: Listener(
                              onPointerDown: (e) {
                                _fingers.add(e.pointer);
                                _holding.value = true;
                              },
                              onPointerUp: _release,
                              onPointerCancel: _release,
                              child: RepaintBoundary(
                                  child: InteractiveMap(
                                touch: (
                                  tool: _tool,
                                  placement: _pending,
                                  select: _select
                                ),
                              ))));
                    })),
                    if (source == StrategySource.cloud)
                      const Positioned(
                          left: 0, top: 6, child: StrategyPresenceAvatars()),
                    const StorePageLoading(),
                  ])),
                ])),
                SizedBox(
                  width: beside ? dockExtent : null,
                  height: beside ? null : dockExtent,
                  child: _controls(dock),
                ),
              ]);
        })))));
  }

  Widget _roster(SelectedItem? selected) {
    final l = context.l10n;
    final kit = _kit;
    final pending = _pending;
    final team = ref.watch(teamProvider);
    final placed = ref
        .watch(agentProvider)
        .where((a) => a.isAlly == team)
        .map((a) => a.type)
        .toSet();
    final ability = selected?.kind == SelectableKind.ability
        ? ref
            .watch(abilityProvider)
            .where((a) => a.id == selected!.id)
            .firstOrNull
        : null;
    final name = ability?.data.name ?? kit?.name;
    final label = pending != null
        ? l.touchPlace(pending.label)
        : name == null
            ? l.touchChoose
            : selected == null
                ? l.gameName(name)
                : '${l.gameName(name)}\n${l.touchMove}';
    final actions = _actions(selected);
    return Column(children: [
      Row(children: [
        if (actions.length <= 3) const _TeamSwitch(),
        Expanded(child: _ContextRow(label: label, actions: actions)),
      ]),
      SizedBox(
          height: 48,
          child: Row(children: [
            if (kit != null)
              for (final ability in kit.abilities)
                Expanded(
                    child: _Button(
                  key: ValueKey('touch-ability-${ability.index}'),
                  label: l.gameName(ability.name),
                  active:
                      pending is AbilityPlacement && pending.ability == ability,
                  onTap: () => _arm(pending is AbilityPlacement &&
                          pending.ability == ability
                      ? null
                      : AbilityPlacement(ability, l.gameName(ability.name))),
                  child: Column(children: [
                    Expanded(child: AbilityBarIcon(ability.iconPath)),
                    Text(l.gameName(ability.name),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11)),
                  ]),
                ))
            else
              Expanded(
                  child: Center(
                      child: Text(l.touchSelect,
                          style: TextStyle(
                              fontSize: 12, color: _theme.mutedForeground)))),
          ])),
      Expanded(child: LayoutBuilder(builder: (context, c) {
        final count = (c.maxWidth / 44).floor().clamp(4, 10);
        final rows = (_agents.length / count).ceil();
        final height = (c.maxHeight / rows)
            .clamp(44.0, math.max(44.0, c.maxWidth / count));
        return GridView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          itemCount: _agents.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: count, mainAxisExtent: height.toDouble()),
          itemBuilder: (context, index) {
            final agent = _agents[index];
            final armed = pending is AgentPlacement && pending.agent == agent;
            return _Button(
              key: ValueKey('touch-agent-${agent.type.name}'),
              label: l.gameName(agent.name),
              active: armed,
              onTap: () => _arm(
                  armed ? null : AgentPlacement(agent, l.gameName(agent.name))),
              child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Stack(fit: StackFit.expand, children: [
                    ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: ColoredBox(
                            color: armed ? _theme.primary : _theme.secondary,
                            child: Image.asset(agent.iconPath,
                                fit: BoxFit.cover,
                                width: double.infinity,
                                height: double.infinity))),
                    if (agent == kit && !armed)
                      DecoratedBox(
                          decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(6),
                              border:
                                  Border.all(color: _theme.primary, width: 2))),
                    if (placed.contains(agent.type))
                      Positioned(
                          right: 0,
                          bottom: 0,
                          child: DecoratedBox(
                              decoration: BoxDecoration(
                                  color: _theme.card, shape: BoxShape.circle),
                              child: Icon(LucideIcons.check,
                                  size: 14,
                                  color: (team
                                          ? Settings.allyOutlineColor
                                          : Settings.enemyOutlineColor)
                                      .withAlpha(255)))),
                  ])),
            );
          },
        );
      })),
    ]);
  }

  List<Widget> _actions(SelectedItem? item) {
    final l = context.l10n;
    if (_pending != null)
      return [_icon(l.commonCancel, LucideIcons.x, () => _arm(null))];
    if (item == null) return [];
    final id = item.id;
    DeleteTargetType? rotation;
    if (item.kind == SelectableKind.ability &&
        ref
            .watch(abilityProvider)
            .any((a) => a.id == id && abilityShowsRotation(a)))
      rotation = DeleteTargetType.ability;
    if (item.kind == SelectableKind.utility &&
        ref.watch(utilityProvider).any((u) =>
            u.id == id &&
            UtilityData.usesRotation(u.type) &&
            !u.isFullCircleCone)) rotation = DeleteTargetType.utility;
    final agent = ref.watch(agentProvider).where((a) => a.id == id).firstOrNull;
    if (agent is PlacedViewConeAgent) rotation = DeleteTargetType.agent;
    void rotate(bool clockwise) =>
        rotateItem(ref, rotation!, id, clockwise: clockwise);
    return [
      if (agent is PlacedAgent || agent is PlacedViewConeAgent)
        _icon(l.captionCardVisionConeName, LucideIcons.scanEye, () {
          final notifier = ref.read(agentProvider.notifier);
          if (agent is PlacedViewConeAgent) {
            notifier.convertViewConeAgentToPlain(id: id);
          } else {
            const preset = UtilityType.viewCone180;
            notifier.convertPlainAgentToViewCone(
                id: id,
                presetType: preset,
                rotation: 0,
                length: UtilityData.getViewConePreset(preset).defaultLength);
          }
        }, active: agent is PlacedViewConeAgent),
      if (rotation != null) ...[
        _icon(l.shortcutRotateCounterclockwise, LucideIcons.rotateCcw,
            () => rotate(false)),
        _icon(l.shortcutRotateClockwise, LucideIcons.rotateCw,
            () => rotate(true)),
      ],
      if (item.kind == SelectableKind.text)
        _icon(l.commonEdit, LucideIcons.pencil, () async {
          final original =
              ref.read(textProvider).firstWhere((t) => t.id == id).text;
          final edited = await _editText(context, original);
          if (edited != null &&
              mounted &&
              ref.read(canvasSelectionProvider).contains(item))
            ref.read(textProvider.notifier).commitText(id, edited);
        }),
      _icon(l.commonDelete, LucideIcons.trash2,
          ref.read(canvasSelectionProvider.notifier).deleteSelected),
      _icon(l.commonDone, LucideIcons.check, () => _select(null)),
    ];
  }
}
