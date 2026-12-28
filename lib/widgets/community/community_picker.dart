import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/community_models.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/community_provider.dart';
import 'package:icarus/widgets/community/community_post_card.dart';

const double _padding = 18;

final List<AgentData> communityAgentsByName = [...AgentData.agents.values]
  ..sort((a, b) => a.name.compareTo(b.name));

final List<MapValue> communityMapsByName = [...MapValue.values]
  ..sort((a, b) => Maps.displayName(a).compareTo(Maps.displayName(b)));

/// Every map, agent and side, to pick by clicking instead of typing.
class CommunityPicker extends ConsumerWidget {
  const CommunityPicker({
    super.key,
    required this.onMap,
    required this.onAgent,
    required this.onSide,
  });

  final ValueChanged<MapValue> onMap;
  final ValueChanged<AgentType> onAgent;
  final ValueChanged<CommunitySide> onSide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(communityFilterProvider);
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        _padding,
        16,
        _padding,
        _padding,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const columns = 7;
          const gap = 6.0;
          final tileWidth =
              (constraints.maxWidth - gap * (columns - 1)) / columns;
          final halfWidth = (constraints.maxWidth - 24) / 2;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _SectionLabel(l10n.communityFilterMap),
              Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final map in communityMapsByName)
                    _MapTile(
                      map: map,
                      width: tileWidth,
                      selected: filter.map == map,
                      onTap: () => onMap(map),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              // A line per role, its name beside its agents: big enough to
              // hit, and no taller than two wrapped columns.
              for (final role in const [
                AgentRole.duelist,
                AgentRole.controller,
                AgentRole.initiator,
                AgentRole.sentinel,
              ]) ...[
                Row(
                  children: [
                    SizedBox(
                      width: _roleLabelWidth,
                      child: _RoleLabel(role: role),
                    ),
                    Expanded(
                      child: _AgentGroup(
                        role: role,
                        selected: filter.agents,
                        onAgent: onAgent,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
              ],
              const SizedBox(height: 10),
              _SectionLabel(l10n.communityFilterSide),
              Row(
                children: [
                  for (final (index, side) in const [
                    CommunitySide.attack,
                    CommunitySide.defense,
                  ].indexed) ...[
                    if (index > 0) const SizedBox(width: 24),
                    SizedBox(
                      width: halfWidth,
                      child: _SideButton(
                        side: side,
                        selected: filter.side == side,
                        onTap: () => onSide(side),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _RoleLabel extends StatelessWidget {
  const _RoleLabel({required this.role});

  final AgentRole role;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: EdgeInsets.zero,
      child: Row(
        children: [
          Image.asset(
            'assets/agents/${agentRoleNames[role]}.webp',
            width: 14,
            height: 14,
            cacheWidth: 42,
          ),
          const SizedBox(width: 6),
          Text(
            switch (role) {
              AgentRole.duelist => l10n.communityRoleDuelists,
              AgentRole.controller => l10n.communityRoleControllers,
              AgentRole.initiator => l10n.communityRoleInitiators,
              AgentRole.sentinel => l10n.communityRoleSentinels,
            },
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

/// All nine duelists fit on one line beside the role's name.
const double _agentSize = 40;
const double _agentGap = 6;
const double _roleLabelWidth = 116;

class _AgentGroup extends StatelessWidget {
  const _AgentGroup({
    required this.role,
    required this.selected,
    required this.onAgent,
  });

  final AgentRole role;
  final List<AgentType> selected;
  final ValueChanged<AgentType> onAgent;

  @override
  Widget build(BuildContext context) {
    final agents = [
      for (final agent in communityAgentsByName)
        if (agent.role == role) agent,
    ];
    return Wrap(
      spacing: _agentGap,
      runSpacing: _agentGap,
      children: [
        for (final agent in agents)
          _AgentToggle(
            agent: agent,
            selected: selected.contains(agent.type),
            dimmed: selected.isNotEmpty && !selected.contains(agent.type),
            onTap: () => onAgent(agent.type),
          ),
      ],
    );
  }
}

class _AgentToggle extends StatefulWidget {
  const _AgentToggle({
    required this.agent,
    required this.selected,
    required this.dimmed,
    required this.onTap,
  });

  final AgentData agent;
  final bool selected;
  final bool dimmed;
  final VoidCallback onTap;

  @override
  State<_AgentToggle> createState() => _AgentToggleState();
}

class _AgentToggleState extends State<_AgentToggle> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;
    return Tooltip(
      message: context.l10n.gameName(widget.agent.name),
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 150),
            curve: Settings.easeOut,
            opacity: widget.dimmed && !_hovered ? 0.55 : 1,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              curve: Settings.easeOut,
              width: _agentSize,
              height: _agentSize,
              padding: const EdgeInsets.all(1),
              decoration: BoxDecoration(
                color: theme.card,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  width: 2,
                  color: widget.selected
                      ? Settings.accentInk
                      : _hovered
                          ? theme.input
                          : Colors.transparent,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: Image.asset(widget.agent.iconPath, cacheWidth: 96),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MapTile extends StatefulWidget {
  const _MapTile({
    required this.map,
    required this.width,
    required this.selected,
    required this.onTap,
  });

  final MapValue map;
  final double width;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_MapTile> createState() => _MapTileState();
}

class _MapTileState extends State<_MapTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Settings.easeOut,
          width: widget.width,
          height: 44,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              width: 2,
              color: widget.selected
                  ? Settings.accentInk
                  : _hovered
                      ? theme.input
                      : theme.border,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.asset(
                  'assets/maps/thumbnails/${Maps.mapNames[widget.map]}_thumbnail.webp',
                  fit: BoxFit.cover,
                  cacheWidth: 200,
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x00000000), Color(0xB3000000)],
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.bottomLeft,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(7, 0, 4, 4),
                    child: Text(
                      context.l10n.mapName(widget.map),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SideButton extends StatefulWidget {
  const _SideButton({
    required this.side,
    required this.selected,
    required this.onTap,
  });

  final CommunitySide side;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_SideButton> createState() => _SideButtonState();
}

class _SideButtonState extends State<_SideButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;
    final color = widget.side == CommunitySide.attack
        ? Settings.attackColor
        : Settings.defenderColor;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Settings.easeOut,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hovered ? theme.input : theme.secondary,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              width: 2,
              color: widget.selected ? Settings.accentInk : Colors.transparent,
            ),
          ),
          child: Text(
            communitySideLabel(context.l10n, widget.side),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ),
      ),
    );
  }
}
