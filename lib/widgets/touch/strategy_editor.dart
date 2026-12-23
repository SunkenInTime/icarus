import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/shortcut_info.dart';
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
import 'package:icarus/widgets/text_editing_shortcut_scope.dart';
import 'package:icarus/widgets/touch/canvas.dart';
import 'package:icarus/widgets/touch/fullscreen_stub.dart'
    if (dart.library.js_interop) 'package:icarus/widgets/touch/fullscreen_web.dart';
import 'package:icarus/widgets/touch/pages.dart';
import 'package:icarus/widgets/touch/placement.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

part 'tools.dart';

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
  late final VoidCallback _stopWatchingFullscreen;
  late final bool _openedInFullscreen;

  @override
  void initState() {
    super.initState();
    _openedInFullscreen = isFullscreen;
    _stopWatchingFullscreen = watchFullscreen(() => setState(() {}));
  }

  final _fingers = <int>{};
  final _holding = ValueNotifier(false);
  bool _sliding = false;

  void _slide(bool active) {
    if (!mounted) return;
    setState(() => _sliding = active);
    _holding.value = active || _fingers.isNotEmpty;
  }

  Widget _draggable(TouchPlacement placement, String icon, Widget child,
      {bool scrollable = false}) {
    return Draggable<TouchPlacement>(
      data: placement,
      affinity: scrollable ? Axis.horizontal : null,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: () => _slide(true),
      onDragEnd: (_) => _slide(false),
      feedback: FractionalTranslation(
        translation: const Offset(-.5, -.5),
        child: Opacity(
          opacity: .75,
          child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset(icon, width: 36, height: 36)),
        ),
      ),
      child: child,
    );
  }

  @override
  void dispose() {
    _stopWatchingFullscreen();
    if (!_openedInFullscreen && isFullscreen) {
      toggleFullscreen().catchError((Object error) {
        debugPrint('Leaving full screen failed: $error');
      });
    }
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
    if (!mounted) return;
    _fingers.remove(event.pointer);
    _holding.value = _sliding || _fingers.isNotEmpty;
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
    final theme = ShadTheme.of(context).colorScheme;
    final l = context.l10n;
    ref.listen(strategyPageSessionProvider.select((s) => s.activePageId),
        (_, __) {
      for (final pointer in _fingers) {
        WidgetsBinding.instance.cancelPointer(pointer);
      }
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
    final session = ref.watch(strategyPageSessionProvider);
    final page = session.availablePageIds.indexOf(session.activePageId ?? '');
    final pageCount = session.availablePageIds.length;
    final tabs = [
      (LucideIcons.users, l.sidebarAgentsTitle),
      (LucideIcons.pencil, l.shortcutDraw),
      (LucideIcons.shapes, l.sidebarToolsTitle),
      (
        LucideIcons.layers,
        pageCount > 1 && page >= 0 && beside
            ? '${l.touchPages} ${page + 1}/$pageCount'
            : l.touchPages
      ),
    ];
    Widget? stepper;
    if (beside &&
        pageCount > 1 &&
        page >= 0 &&
        selected == null &&
        _pending == null) {
      void show(int index) => ref
          .read(strategyProvider.notifier)
          .selectPage(session.availablePageIds[index]);
      stepper = Row(children: [
        _icon(l.shortcutPreviousPage, LucideIcons.chevronLeft,
            page > 0 ? () => show(page - 1) : null),
        Expanded(
            child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(l.pagesBarAutoName(page + 1),
                    style: const TextStyle(fontWeight: FontWeight.w600)))),
        _icon(l.shortcutNextPage, LucideIcons.chevronRight,
            page + 1 < pageCount ? () => show(page + 1) : null),
      ]);
    }
    final tools = IndexedStack(
      index: _panel.index,
      sizing: StackFit.expand,
      children: [
        StrategyEditBoundary(
          child: Listener(
            onPointerDown: (event) => _fingers.add(event.pointer),
            onPointerUp: _release,
            onPointerCancel: _release,
            child: _roster(selected, beside, stepper),
          ),
        ),
        StrategyEditBoundary(
          child: _DrawPanel(
            tool: _tool,
            onTool: (v) => v == TouchTool.select
                ? _open(_Panel.agents)
                : setState(() => _tool = v),
          ),
        ),
        StrategyEditBoundary(
          child: _ToolsPanel(
            onArm: _arm,
            pending: _pending,
            selected: selected,
            actions: _actions(selected),
          ),
        ),
        Column(children: [
          if (selected != null && _panel == _Panel.pages)
            StrategyEditBoundary(
                child: _ContextRow(
                    label: l.touchMove, actions: _actions(selected))),
          const Expanded(child: TouchPages()),
        ]),
      ],
    );
    final navigation = Flex(
      direction: beside ? Axis.vertical : Axis.horizontal,
      children: [
        if ((beside || isFullscreen) && fullscreenAvailable)
          _icon(isFullscreen ? l.touchExitFullscreen : l.touchFullscreen,
              isFullscreen ? LucideIcons.minimize : LucideIcons.maximize,
              () async {
            try {
              await toggleFullscreen();
            } catch (_) {
              if (mounted)
                Settings.showToast(
                    message: l.touchFullscreenFailed,
                    backgroundColor: theme.destructive);
            }
          }),
        for (final (i, tab) in tabs.indexed)
          Expanded(
              child: _Button(
            label: tab.$2,
            active: _panel.index == i,
            onTap: () => _open(_Panel.values[i]),
            child:
                Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(tab.$1, size: 20),
              Flexible(
                  child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(tab.$2,
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w600)))),
            ]),
          )),
      ],
    );
    final header = Flex(
      direction: beside ? Axis.vertical : Axis.horizontal,
      children: [
        _icon(
            widget.backTooltip ?? l.touchViewerLibrary,
            widget.backTooltip == null
                ? LucideIcons.house
                : LucideIcons.chevronLeft,
            widget.onLeave),
        if (beside)
          const TouchStrategyTitle(compact: true)
        else
          const Expanded(child: TouchStrategyTitle()),
        if (source == StrategySource.cloud)
          const CloudSyncButton(style: style)
        else if (source == StrategySource.local)
          const AutoSaveButton(style: style),
        if (beside) const Spacer(),
        StrategyEditBoundary(
          child: Flex(
            direction: beside ? Axis.vertical : Axis.horizontal,
            verticalDirection: VerticalDirection.up,
            children: [
              _icon(l.shortcutUndo, LucideIcons.undo2,
                  history.isEmpty ? null : actions.undoAction),
              _icon(l.shortcutRedo, LucideIcons.redo2,
                  actions.poppedItems.isEmpty ? null : actions.redoAction),
            ],
          ),
        ),
      ],
    );
    final art = Maps.mapViewBox[map]!;
    final canvas = Stack(fit: StackFit.expand, children: [
      Center(child: LayoutBuilder(builder: (context, bounds) {
        final height = math.min(
            bounds.maxHeight, (bounds.maxWidth - 12) * art.height / art.width);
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
                select: _select,
                sliding: _sliding
              ),
            )),
          ),
        );
      })),
      if (source == StrategySource.cloud)
        const Positioned(left: 0, top: 6, child: StrategyPresenceAvatars()),
      const StorePageLoading(),
    ]);
    final editor = Scaffold(
      resizeToAvoidBottomInset: false,
      body: SafeArea(child: CanvasPaste(child: EditorInputGate(
        child: LayoutBuilder(builder: (context, c) {
          const strip = 52.0;
          const rail = 64.0;
          final room = c.maxWidth - strip - rail;
          final short = c.maxHeight < 320;
          final toolWidth = math.min(
              (room - c.maxHeight * 1.08)
                  .clamp(short ? 328.0 : 274.0, short ? 368.0 : 344.0),
              math.max(240.0, room * (short ? .55 : .53)));
          final available = math.max(0.0, c.maxHeight - 48);
          final idealDock = (c.maxWidth / 8).clamp(44.0, 56.0) * 4 + 150;
          final dockHeight = math
              .max(math.min(idealDock, available * .535),
                  available - (c.maxWidth - 12) * art.height / art.width)
              .clamp(0.0, available * .56);
          return Flex(
            direction: beside ? Axis.horizontal : Axis.vertical,
            children: [
              SizedBox(
                  width: beside ? strip : null,
                  height: beside ? null : 48,
                  child: _controls(header)),
              Expanded(child: canvas),
              SizedBox(
                width: beside ? toolWidth : null,
                height: beside ? null : math.max(0, dockHeight - 58),
                child: _controls(ColoredBox(color: theme.card, child: tools)),
              ),
              SizedBox(
                width: beside ? rail : null,
                height: beside ? null : 58,
                child: _controls(Padding(
                  padding: beside
                      ? const EdgeInsets.all(2)
                      : const EdgeInsets.fromLTRB(4, 4, 4, 6),
                  child: navigation,
                )),
              ),
            ],
          );
        }),
      ))),
    );
    return FocusableActionDetector(
      autofocus: true,
      includeFocusSemantics: false,
      actions: {
        NavigationActionIntent: CallbackAction<NavigationActionIntent>(
          onInvoke: (_) {
            _open(_Panel.agents);
            return null;
          },
        ),
      },
      child: editor,
    );
  }

  Widget _roster(SelectedItem? selected, bool beside, Widget? stepper) {
    final l = context.l10n;
    final theme = ShadTheme.of(context).colorScheme;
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
    final actions = _actions(selected);
    final label = pending != null
        ? l.touchPlace(pending.label)
        : name == null
            ? (beside ? l.touchPickAgent : l.touchChoose)
            : selected == null || actions.length >= 4
                ? l.gameName(name)
                : '${l.gameName(name)}\n${l.touchMove}';
    Widget abilityButton(AbilityInfo ability) {
      final name = l.gameName(ability.name);
      final active = pending is AbilityPlacement && pending.ability == ability;
      final placement = AbilityPlacement(ability, name);
      final button = _Button(
        key: ValueKey('touch-ability-${ability.index}'),
        label: name,
        active: active,
        onTap: () => _arm(active ? null : placement),
        child: Column(children: [
          Expanded(child: AbilityBarIcon(ability.iconPath)),
          SizedBox(
              height: beside ? 26 : 14,
              child: Center(
                  child: Text(name,
                      textAlign: TextAlign.center,
                      maxLines: beside ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, height: 1.15)))),
        ]),
      );
      return beside ? _draggable(placement, ability.iconPath, button) : button;
    }

    final abilities = SizedBox(
      height: beside ? 56 : 48,
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (kit != null)
          for (final ability in kit.abilities)
            Expanded(child: abilityButton(ability))
        else
          Expanded(
              child: Center(
                  child: Text(l.touchSelect,
                      style: TextStyle(
                          fontSize: 12, color: theme.mutedForeground)))),
      ]),
    );
    return Column(children: [
      SizedBox(
          height: 44,
          child: Row(children: [
            if (beside ? actions.isEmpty : actions.length <= 3)
              const _TeamSwitch(),
            Expanded(
                child: stepper ?? _ContextRow(label: label, actions: actions)),
          ])),
      if (!beside) abilities,
      Expanded(child: LayoutBuilder(builder: (context, c) {
        final count = beside
            ? (c.maxHeight < 220 && c.maxWidth >= 288 ? 8 : 6)
            : (c.maxWidth / 44).floor().clamp(4, 10);
        final rows = (_agents.length / count).ceil();
        final height = (c.maxHeight / rows)
            .clamp(beside ? 36.0 : 44.0, math.max(44.0, c.maxWidth / count));
        return GridView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          itemCount: _agents.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: count, mainAxisExtent: height.toDouble()),
          itemBuilder: (context, index) {
            final agent = _agents[index];
            final armed = pending is AgentPlacement && pending.agent == agent;
            final placement = AgentPlacement(agent, l.gameName(agent.name));
            final button = _Button(
              key: ValueKey('touch-agent-${agent.type.name}'),
              label: l.gameName(agent.name),
              active: armed,
              onTap: () => _arm(armed ? null : placement),
              child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Stack(fit: StackFit.expand, children: [
                    ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: ColoredBox(
                            color: armed
                                ? theme.primary
                                : team
                                    ? theme.secondary
                                    : Color.alphaBlend(
                                        Settings.enemyOutlineColor
                                            .withAlpha(90),
                                        theme.secondary),
                            child: Image.asset(agent.iconPath,
                                fit: BoxFit.cover,
                                width: double.infinity,
                                height: double.infinity))),
                    if (agent == kit && !armed)
                      DecoratedBox(
                          decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(6),
                              border:
                                  Border.all(color: theme.primary, width: 2))),
                    if (placed.contains(agent.type))
                      Positioned(
                          right: 0,
                          bottom: 0,
                          child: DecoratedBox(
                              decoration: BoxDecoration(
                                  color: theme.card, shape: BoxShape.circle),
                              child: Icon(LucideIcons.check,
                                  size: 14,
                                  color: (team
                                          ? Settings.allyOutlineColor
                                          : Settings.enemyOutlineColor)
                                      .withAlpha(255)))),
                  ])),
            );
            return beside
                ? _draggable(placement, agent.iconPath, button,
                    scrollable: height * rows > c.maxHeight + 0.01)
                : button;
          },
        );
      })),
      if (beside) abilities,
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
      _icon(l.commonDelete, LucideIcons.trash2,
          ref.read(canvasSelectionProvider.notifier).deleteSelected),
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
      _icon(l.commonDone, LucideIcons.check, () => _select(null)),
    ];
  }
}
