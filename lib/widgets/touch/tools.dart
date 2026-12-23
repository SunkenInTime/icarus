part of 'strategy_editor.dart';

class _Button extends StatelessWidget {
  const _Button(
      {super.key,
      required this.label,
      required this.onTap,
      required this.child,
      this.active = false});
  final String label;
  final VoidCallback? onTap;
  final Widget child;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context).colorScheme;
    final color = active
        ? theme.primaryForeground
        : onTap == null
            ? theme.border
            : theme.mutedForeground;
    return Semantics(
        label: label,
        button: true,
        selected: active,
        enabled: onTap != null,
        onTap: onTap,
        excludeSemantics: true,
        child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: PressScale(
              enabled: onTap != null,
              child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Container(
                    height: 44,
                    alignment: Alignment.center,
                    decoration:
                        active ? Settings.raised(theme.primary, 8) : null,
                    child: IconTheme(
                        data: IconThemeData(size: 20, color: color),
                        child: DefaultTextStyle.merge(
                            style: TextStyle(color: color), child: child)),
                  )),
            )));
  }
}

Widget _icon(String label, IconData icon, VoidCallback? onTap,
        {bool active = false}) =>
    SizedBox.square(
      dimension: 44,
      child: _Button(
          label: label, active: active, onTap: onTap, child: Icon(icon)),
    );

class _ContextRow extends StatelessWidget {
  const _ContextRow({required this.label, required this.actions});
  final String label;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => SizedBox(
      height: 44,
      child: Row(children: [
        const SizedBox(width: 12),
        Expanded(
            child: Text(label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontWeight: FontWeight.w600, fontSize: 14))),
        ...actions,
      ]));
}

class _TeamSwitch extends ConsumerWidget {
  const _TeamSwitch();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ally = ref.watch(teamProvider);
    final label =
        ally ? context.l10n.sidebarTeamAlly : context.l10n.sidebarTeamEnemy;
    return SizedBox(
        width: 90,
        child: _Button(
            label: label,
            onTap: () => ref.read(teamProvider.notifier).isAlly(!ally),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: (ally
                              ? Settings.allyOutlineColor
                              : Settings.enemyOutlineColor)
                          .withAlpha(255))),
              const SizedBox(width: 6),
              Flexible(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: ShadTheme.of(context).colorScheme.foreground,
                          fontSize: 13,
                          fontWeight: FontWeight.w600))),
              const SizedBox(width: 4),
              const Icon(LucideIcons.arrowLeftRight, size: 14),
            ])));
  }
}

class _DrawPanel extends ConsumerWidget {
  const _DrawPanel({required this.tool, required this.onTool});
  final TouchTool tool;
  final ValueChanged<TouchTool> onTool;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ShadTheme.of(context).colorScheme;
    final pen = ref.watch(penProvider);
    final update = ref.read(penProvider.notifier).updateValue;
    final l = context.l10n;
    final colors = [
      l.shapeToolsColorWhite,
      l.shapeToolsColorRed,
      l.shapeToolsColorBlue,
      l.shapeToolsColorYellow,
      l.shapeToolsColorGreen
    ];
    final erasing = tool == TouchTool.erase;
    final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
    Widget section(String text) => Padding(
          padding: const EdgeInsets.only(left: 8, top: 4),
          child: Text(text,
              style: TextStyle(color: theme.mutedForeground, fontSize: 12)),
        );
    return ListView(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [
          _ContextRow(
              label: erasing ? l.sidebarEraserTooltip : l.touchDraw,
              actions: [
                _icon(l.commonDone, LucideIcons.check,
                    () => onTool(TouchTool.select)),
              ]),
          if (wide) section(l.drawingToolsShapeLabel),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            for (final (mode, icon, label) in [
              (
                PenMode.freeDraw,
                LucideIcons.pencil,
                l.drawingToolsFreeDrawTooltip
              ),
              (
                PenMode.line,
                LucideIcons.minus,
                l.drawingToolsStraightLineTooltip
              ),
              (
                PenMode.square,
                LucideIcons.square,
                l.drawingToolsRectangleTooltip
              ),
              (
                PenMode.ellipse,
                LucideIcons.circle,
                l.drawingToolsEllipseTooltip
              ),
            ])
              _icon(label, icon, () {
                onTool(TouchTool.draw);
                update(penMode: mode);
              }, active: !erasing && pen.penMode == mode),
            _icon(l.sidebarEraserTooltip, LucideIcons.eraser,
                () => onTool(TouchTool.erase),
                active: erasing),
          ]),
          if (wide) section(l.drawingToolsColorLabel),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            for (final (i, option) in Settings.penColors.indexed)
              SizedBox.square(
                  dimension: 44,
                  child: _Button(
                      label: colors[i],
                      onTap: () {
                        onTool(TouchTool.draw);
                        update(color: option.color);
                      },
                      child: Container(
                          width: 30,
                          height: 30,
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                  color: pen.color == option.color
                                      ? theme.foreground
                                      : Colors.transparent,
                                  width: 2)),
                          child: DecoratedBox(
                              decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: option.color))))),
          ]),
          if (wide) section(l.drawingToolsThicknessLabel),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            for (final thickness in Settings.strokeThicknessOptions)
              SizedBox.square(
                  dimension: 44,
                  child: _Button(
                      label: '${l.drawingToolsThicknessLabel} $thickness',
                      active: pen.thickness == thickness,
                      onTap: () {
                        onTool(TouchTool.draw);
                        update(thickness: thickness);
                      },
                      child: Container(
                          height: thickness,
                          width: 24,
                          decoration: BoxDecoration(
                              color: theme.foreground,
                              borderRadius: BorderRadius.circular(8))))),
          ]),
          Row(children: [
            for (final (name, icon, active, toggle) in [
              (
                l.drawingToolsArrowTooltip,
                LucideIcons.arrowUpRight,
                pen.hasArrow,
                pen.penMode == PenMode.freeDraw || pen.penMode == PenMode.line
                    ? () => update(hasArrow: !pen.hasArrow)
                    : null
              ),
              (
                l.drawingToolsDottedLineTooltip,
                LucideIcons.ellipsis,
                pen.isDotted,
                () => update(isDotted: !pen.isDotted)
              ),
            ])
              Expanded(
                  child: _Button(
                      label: name,
                      active: active && toggle != null,
                      onTap: toggle == null
                          ? null
                          : () {
                              onTool(TouchTool.draw);
                              toggle();
                            },
                      child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(icon),
                            const SizedBox(width: 6),
                            Flexible(
                                child: Text(name,
                                    style: const TextStyle(fontSize: 12),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis)),
                          ]))),
          ]),
        ]);
  }
}

class _ToolsPanel extends StatelessWidget {
  const _ToolsPanel(
      {required this.onArm,
      required this.pending,
      required this.actions,
      required this.selected});
  final ValueChanged<TouchPlacement?> onArm;
  final TouchPlacement? pending;
  final List<Widget> actions;
  final SelectedItem? selected;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final type =
        switch (pending) { UtilityPlacement(:final type) => type, _ => null };
    Widget utility(UtilityType u, String label, Widget icon) => _Button(
        label: label,
        active: type == u,
        onTap: () => onArm(type == u ? null : UtilityPlacement(u, label)),
        child: icon);
    return ListView(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        children: [
          _ContextRow(
              label: pending != null
                  ? l.touchPlace(pending!.label)
                  : selected != null
                      ? l.touchMove
                      : l.touchSelect,
              actions: actions),
          Row(children: [
            Expanded(
                child:
                    utility(UtilityType.spike, l.gameSpike, Text(l.gameSpike))),
            Expanded(
                child: _Button(
                    label: l.sidebarAddTextTooltip,
                    active: pending is TextPlacement,
                    onTap: () async {
                      final value = await _editText(context, '');
                      if (value != null && context.mounted)
                        onArm(TextPlacement(value));
                    },
                    child: Text(l.sidebarAddTextTooltip))),
          ]),
          Row(children: [
            const _TeamSwitch(),
            for (final u in [
              UtilityType.controller,
              UtilityType.duelist,
              UtilityType.initiator,
              UtilityType.sentinel
            ])
              Expanded(
                  child: utility(
                      u,
                      l.gameName(u.name),
                      Image.asset('assets/agents/${u.name}.webp',
                          width: 26, height: 26))),
          ]),
          Row(children: [
            Expanded(
                child: Text(l.captionCardVisionConeName,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12))),
            for (final u in [
              UtilityType.viewCone180,
              UtilityType.viewCone90,
              UtilityType.viewCone40
            ])
              Expanded(
                  child: utility(
                      u,
                      l.captionCardVisionConeName,
                      Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(LucideIcons.eye, size: 16),
                            Text(' ${UtilityData.getViewConeAngle(u).round()}°',
                                style: const TextStyle(fontSize: 12)),
                          ]))),
          ]),
        ]);
  }
}

Future<String?> _editText(BuildContext context, String initial) {
  var text = initial;
  return showShadDialog<String>(
      context: context,
      builder: (ctx) => ShadDialog(
            actionsPinned: false,
            title: Text(ctx.l10n.captionCardTextName),
            actions: [
              ShadButton.secondary(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(ctx.l10n.commonCancel)),
              ShadButton(
                  onPressed: () {
                    if (text.trim().isNotEmpty) Navigator.pop(ctx, text.trim());
                  },
                  child: Text(ctx.l10n.commonDone)),
            ],
            child: TextEditingShortcutScope(
                child: ShadInput(
                    initialValue: initial,
                    autofocus: true,
                    maxLines: 3,
                    onChanged: (s) => text = s)),
          ));
}
