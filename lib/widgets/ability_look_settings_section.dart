import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/abilities.dart';
import 'package:icarus/const/ability_range_opacity.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/widgets/custom_segmented_tabs.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_look.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_range_fill.dart';
import 'package:icarus/widgets/settings_scope_card.dart';
import 'package:icarus/widgets/text_editing_shortcut_scope.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

enum _AbilityLookPreset { full, iconsOnly, custom }

class AbilityLookSettingsSection extends ConsumerStatefulWidget {
  const AbilityLookSettingsSection({super.key});

  @override
  ConsumerState<AbilityLookSettingsSection> createState() =>
      _AbilityLookSettingsSectionState();
}

class _AbilityLookSettingsSectionState
    extends ConsumerState<AbilityLookSettingsSection> {
  bool _customPicked = false;

  void _setHidden(Set<AbilityLookPart> hidden) {
    ref.read(appPreferencesProvider.notifier).setAbilityLookHiddenParts([
      for (final part in AbilityLookPart.values)
        if (hidden.contains(part)) part.name,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final preferences = ref.watch(appPreferencesProvider);
    final hidden = hiddenAbilityLookParts(preferences);
    final opacity = preferences.abilityLookRangeOpacityPercent;
    final preset = _customPicked
        ? _AbilityLookPreset.custom
        : hidden.isEmpty
            ? _AbilityLookPreset.full
            : hidden.length == AbilityLookPart.values.length
                ? _AbilityLookPreset.iconsOnly
                : _AbilityLookPreset.custom;

    return SettingsScopeCard(
      title: l10n.abilityLookTitle,
      description: l10n.abilityLookDescription,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 16),
          CustomSegmentedTabs<_AbilityLookPreset>(
            key: const ValueKey('ability-look-preset'),
            compactness: 0.6,
            value: preset,
            items: [
              SegmentedTabItem(
                value: _AbilityLookPreset.full,
                child: Text(l10n.abilityLookFull),
              ),
              SegmentedTabItem(
                value: _AbilityLookPreset.iconsOnly,
                child: Text(l10n.abilityLookIconsOnly),
              ),
              SegmentedTabItem(
                value: _AbilityLookPreset.custom,
                child: Text(l10n.abilityLookCustom),
              ),
            ],
            onChanged: (value) {
              setState(
                  () => _customPicked = value == _AbilityLookPreset.custom);
              switch (value) {
                case _AbilityLookPreset.full:
                  _setHidden(const {});
                case _AbilityLookPreset.iconsOnly:
                  _setHidden(AbilityLookPart.values.toSet());
                case _AbilityLookPreset.custom:
                  break;
              }
            },
          ),
          const SizedBox(height: 14),
          _AbilityLookPreview(
            hidden: hidden,
            strength: abilityRangeStrength(opacity),
          ),
          const SizedBox(height: 8),
          _RangeOpacityRow(percent: opacity),
          const SizedBox(height: 12),
          Text(
            l10n.abilityLookShowWhenPlaced,
            style: ShadTheme.of(context).textTheme.small.copyWith(
                  color: Settings.tacticalVioletTheme.mutedForeground,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
          ),
          const SizedBox(height: 2),
          for (final (index, part) in AbilityLookPart.values.indexed) ...[
            if (index > 0) const SettingsItemDivider(),
            _AbilityLookPartRow(
              part: part,
              shown: !hidden.contains(part),
              onChanged: (shown) => _setHidden(
                shown ? (hidden.toSet()..remove(part)) : {...hidden, part},
              ),
            ),
          ],
          const SizedBox(height: 12),
          const _AbilityLookExceptions(),
        ],
      ),
    );
  }
}

/// How strongly every newly placed ability draws its ranges.
class _RangeOpacityRow extends ConsumerWidget {
  const _RangeOpacityRow({required this.percent});

  final int percent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.abilityLookRangeOpacity),
              const SizedBox(height: 2),
              Text(
                l10n.abilityLookRangeOpacityLineups,
                style: ShadTheme.of(context).textTheme.small.copyWith(
                      color: Settings.tacticalVioletTheme.mutedForeground,
                      fontSize: 12,
                      height: 1.35,
                    ),
              ),
            ],
          ),
          CustomSegmentedTabs<int>(
            key: const ValueKey('ability-look-range-opacity'),
            compactness: 0.6,
            value: percent,
            items: [
              for (final step in abilityRangeOpacitySteps)
                SegmentedTabItem(
                  value: step,
                  child: Text(l10n.shapeToolsOpacityPercent(step)),
                ),
            ],
            onChanged: ref
                .read(appPreferencesProvider.notifier)
                .setAbilityLookRangeOpacity,
          ),
        ],
      ),
    );
  }
}

class _AbilityLookPartRow extends StatelessWidget {
  const _AbilityLookPartRow({
    required this.part,
    required this.shown,
    required this.onChanged,
  });

  final AbilityLookPart part;
  final bool shown;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (icon, label) = switch (part) {
      AbilityLookPart.rangeOutline => (
          LucideIcons.circle,
          l10n.abilityMenuRangeOutline
        ),
      AbilityLookPart.rangeFill => (
          LucideIcons.circleDot,
          l10n.abilityMenuRangeFill
        ),
      AbilityLookPart.innerOutline => (
          LucideIcons.target,
          l10n.abilityMenuInnerOutline
        ),
      AbilityLookPart.innerFill => (
          LucideIcons.disc,
          l10n.abilityMenuInnerFill
        ),
      AbilityLookPart.visionCone => (
          LucideIcons.eye,
          l10n.abilityMenuVisionCone
        ),
    };
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child:
                  Icon(icon, size: 20, color: Settings.settingsAbilityAccent),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(label)),
            ShadCheckbox(
              key: ValueKey('ability-look-${part.name}'),
              value: shown,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }
}

class _PreviewSample {
  const _PreviewSample(this.agent, this.index, this.x, this.radius);

  final AgentType agent;
  final int index;
  final double x;
  final double radius;

  AbilityInfo get info => AgentData.agents[agent]!.abilities[index];
  CircleAbility get circle => info.abilityData! as CircleAbility;
}

const _previewSamples = [
  _PreviewSample(AgentType.fade, 2, 0.17, 112),
  _PreviewSample(AgentType.fade, 1, 0.4, 28),
  _PreviewSample(AgentType.killjoy, 1, 0.63, 62),
  _PreviewSample(AgentType.killjoy, 2, 0.86, 62),
];

double _previewScale(double width) => (width / 800).clamp(0.45, 1.0);

double _previewChipSize(double scale) => 26 * scale.clamp(0.7, 1.0);

class _AbilityLookPreview extends StatelessWidget {
  const _AbilityLookPreview({required this.hidden, required this.strength});

  final Set<AbilityLookPart> hidden;
  final double strength;

  @override
  Widget build(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;
    return Container(
      key: const ValueKey('ability-look-preview'),
      height: 168,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: theme.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.border),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final chip = _previewChipSize(_previewScale(constraints.maxWidth));
          return Stack(
            children: [
              for (final part in AbilityLookPart.values)
                Positioned.fill(
                  child: AnimatedOpacity(
                    opacity: hidden.contains(part) ? 0 : strength,
                    duration: const Duration(milliseconds: 200),
                    curve: Settings.easeOut,
                    child: CustomPaint(painter: _PreviewPartPainter(part)),
                  ),
                ),
              for (final sample in _previewSamples)
                Positioned(
                  left: sample.x * constraints.maxWidth - chip / 2,
                  top: constraints.maxHeight / 2 - chip / 2,
                  child:
                      _AbilityChip(iconPath: sample.info.iconPath, size: chip),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _PreviewPartPainter extends CustomPainter {
  _PreviewPartPainter(this.part);

  final AbilityLookPart part;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = _previewScale(size.width);
    final innerRadius = math.max(22 * scale, _previewChipSize(scale) / 2 + 5);
    for (final sample in _previewSamples) {
      final circle = sample.circle;
      final center = Offset(sample.x * size.width, size.height / 2);
      final hasInner = circle.hasInnerRange;
      switch (part) {
        case AbilityLookPart.rangeFill:
          if (hasInner) continue;
          canvas.drawCircle(
            center,
            sample.radius * scale,
            Paint()
              ..color = resolveAbilityRangeFillColor(
                rangeOutlineColor: circle.rangeOutlineColor,
                rangeFillColor: circle.rangeFillColor,
                opacity: circle.opacity,
              ),
          );
        case AbilityLookPart.rangeOutline:
          canvas.drawCircle(
            center,
            sample.radius * scale,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2
              ..color = hasInner
                  ? circle.rangeOutlineColor.withAlpha(100)
                  : circle.rangeOutlineColor,
          );
        case AbilityLookPart.innerFill:
          if (!hasInner) continue;
          canvas.drawCircle(
            center,
            innerRadius,
            Paint()
              ..color = circle.innerRangeColor!.withAlpha(circle.opacity ?? 70),
          );
        case AbilityLookPart.innerOutline:
          if (!hasInner) continue;
          canvas.drawCircle(
            center,
            innerRadius,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2
              ..color = circle.innerRangeColor!,
          );
        case AbilityLookPart.visionCone:
          if (abilityLookParts(sample.info, isLanding: false)
              .contains(AbilityLookPart.visionCone)) {
            const sweep = 100 * math.pi / 180;
            canvas.drawArc(
              Rect.fromCircle(center: center, radius: 150 * scale),
              -sweep / 2,
              sweep,
              true,
              Paint()
                ..color = Settings.tacticalVioletTheme.foreground.withAlpha(36),
            );
          }
      }
    }
  }

  @override
  bool shouldRepaint(_PreviewPartPainter oldDelegate) =>
      oldDelegate.part != part;
}

class _AbilityChip extends StatelessWidget {
  const _AbilityChip({required this.iconPath, required this.size});

  final String iconPath;
  final double size;

  @override
  Widget build(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.14),
      decoration: BoxDecoration(
        color: theme.card,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: theme.input),
      ),
      child: Image.asset(iconPath, cacheWidth: 64),
    );
  }
}

String _exceptionLabel(AppLocalizations l10n, AbilityLookException look) =>
    switch (look.opacityPercent) {
      null => l10n.abilityLookIconOnly,
      final percent => l10n.abilityLookOpacity(percent),
    };

List<AbilityInfo> _abilitiesWithALook() => [
      for (final agent in AgentData.agents.values)
        for (final info in agent.abilities)
          if (hasAbilityRange(info)) info,
    ];

class _AbilityLookExceptions extends ConsumerStatefulWidget {
  const _AbilityLookExceptions();

  @override
  ConsumerState<_AbilityLookExceptions> createState() =>
      _AbilityLookExceptionsState();
}

class _AbilityLookExceptionsState
    extends ConsumerState<_AbilityLookExceptions> {
  final TextEditingController _search = TextEditingController();
  final List<AbilityInfo> _catalog = _abilitiesWithALook();
  bool _open = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _add(AbilityInfo info, AppPreferences preferences) {
    ref.read(appPreferencesProvider.notifier).setAbilityLookException(
          abilityLookKey(info),
          firstAbilityLookException(info, preferences).name,
        );
    _search.clear();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;
    final l10n = context.l10n;
    final preferences = ref.watch(appPreferencesProvider);
    final exceptions = [
      for (final info in _catalog)
        if (abilityLookExceptionFor(preferences, info) case final look?)
          (info, look),
    ];
    final query = _search.text.trim().toLowerCase();
    bool matches(AbilityInfo info) {
      final agent = AgentData.agents[info.type]!.name;
      return [info.name, l10n.gameName(info.name), agent, l10n.gameName(agent)]
          .any((name) => name.toLowerCase().contains(query));
    }

    final results = query.isEmpty
        ? const <AbilityInfo>[]
        : _catalog
            .where((info) =>
                abilityLookExceptionFor(preferences, info) == null &&
                matches(info))
            .take(5)
            .toList();
    final smallMuted = ShadTheme.of(context).textTheme.small.copyWith(
          color: theme.mutedForeground,
          fontSize: 12,
          height: 1.35,
        );

    return Container(
      key: const ValueKey('ability-look-exceptions'),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                const SizedBox(
                  width: 24,
                  height: 24,
                  child: Icon(
                    LucideIcons.crosshair,
                    size: 20,
                    color: Settings.settingsAbilityAccent,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.abilityLookExceptions),
                      const SizedBox(height: 2),
                      Text(
                        exceptions.isEmpty
                            ? hiddenAbilityLookParts(preferences).isEmpty &&
                                    preferences
                                            .abilityLookRangeOpacityPercent ==
                                        100
                                ? l10n.abilityLookExceptionsNone(
                                    l10n.gameName('Haunt'))
                                : l10n.abilityLookExceptionsNoneFull(
                                    l10n.gameName('Haunt'))
                            : l10n.abilityLookExceptionsSummary(
                                exceptions.length,
                                l10n.gameName(exceptions.first.$1.name),
                              ),
                        style: smallMuted,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                for (final (info, _) in exceptions.take(4))
                  Padding(
                    padding: const EdgeInsets.only(right: 2),
                    child: _AbilityChip(iconPath: info.iconPath, size: 24),
                  ),
                if (exceptions.isNotEmpty) const SizedBox(width: 8),
                ShadButton.secondary(
                  key: const ValueKey('ability-look-exceptions-toggle'),
                  size: ShadButtonSize.sm,
                  leading: exceptions.isEmpty
                      ? const Icon(LucideIcons.plus, size: 15)
                      : null,
                  trailing: exceptions.isEmpty
                      ? null
                      : AnimatedRotation(
                          turns: _open ? 0.5 : 0,
                          duration: const Duration(milliseconds: 200),
                          curve: Settings.easeOut,
                          child: const Icon(LucideIcons.chevronDown, size: 15),
                        ),
                  onPressed: () => setState(() => _open = !_open),
                  child: Text(exceptions.isEmpty
                      ? l10n.abilityLookAddAbility
                      : l10n.abilityLookEdit),
                ),
              ],
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Settings.easeOut,
            alignment: Alignment.topCenter,
            child: !_open
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _AbilitySearchField(
                          controller: _search,
                          onChanged: (_) => setState(() {}),
                        ),
                        for (final info in results)
                          _AbilitySearchResult(
                            info: info,
                            adds: firstAbilityLookException(info, preferences),
                            onTap: () => _add(info, preferences),
                          ),
                        if (query.isNotEmpty && results.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 8,
                            ),
                            child: Text(l10n.abilityLookNoMatch,
                                style: smallMuted),
                          ),
                        for (final (index, (info, look))
                            in exceptions.indexed) ...[
                          if (index > 0) const SettingsItemDivider(),
                          _AbilityExceptionRow(info: info, look: look),
                        ],
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _AbilitySearchField extends StatelessWidget {
  const _AbilitySearchField({
    required this.controller,
    required this.onChanged,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;
    return SizedBox(
      height: 38,
      child: TextEditingShortcutScope(
        child: TextField(
          key: const ValueKey('ability-look-search'),
          controller: controller,
          onChanged: onChanged,
          autofocus: true,
          style: TextStyle(color: theme.foreground, fontSize: 13),
          cursorColor: Settings.accentInk,
          decoration: InputDecoration(
            isDense: true,
            hintText: context.l10n.abilityLookSearchHint,
            hintStyle: TextStyle(color: theme.mutedForeground, fontSize: 13),
            prefixIcon: Icon(
              LucideIcons.search,
              size: 17,
              color: theme.mutedForeground,
            ),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            filled: true,
            fillColor: theme.card,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: theme.input),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide:
                  const BorderSide(color: Settings.accentInk, width: 1.4),
            ),
          ),
        ),
      ),
    );
  }
}

class _AbilitySearchResult extends StatelessWidget {
  const _AbilitySearchResult({
    required this.info,
    required this.adds,
    required this.onTap,
  });

  final AbilityInfo info;
  final AbilityLookException adds;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;
    final l10n = context.l10n;
    final muted = ShadTheme.of(context).textTheme.small.copyWith(
          color: theme.mutedForeground,
          fontSize: 12,
        );
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: InkWell(
        key: ValueKey('ability-look-result-${abilityLookKey(info)}'),
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(8),
        hoverColor: theme.secondary.withValues(alpha: 0.6),
        splashFactory: NoSplash.splashFactory,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              _AbilityChip(iconPath: info.iconPath, size: 26),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: l10n.gameName(info.name)),
                    const TextSpan(text: '  '),
                    TextSpan(
                      text: l10n.gameName(AgentData.agents[info.type]!.name),
                      style: muted,
                    ),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Icon(LucideIcons.plus, size: 13, color: theme.mutedForeground),
              const SizedBox(width: 4),
              Text(
                _exceptionLabel(l10n, adds),
                style: muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AbilityExceptionRow extends ConsumerWidget {
  const _AbilityExceptionRow({required this.info, required this.look});

  final AbilityInfo info;
  final AbilityLookException look;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const theme = Settings.tacticalVioletTheme;
    final l10n = context.l10n;
    final key = abilityLookKey(info);
    final preferences = ref.read(appPreferencesProvider.notifier);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          _AbilityChip(iconPath: info.iconPath, size: 26),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.gameName(info.name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  l10n.gameName(AgentData.agents[info.type]!.name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ShadTheme.of(context).textTheme.small.copyWith(
                        color: theme.mutedForeground,
                        fontSize: 11,
                      ),
                ),
              ],
            ),
          ),
          ShadSelect<AbilityLookException>(
            key: ValueKey('ability-look-exception-$key-${look.name}'),
            initialValue: look,
            minWidth: 132,
            selectedOptionBuilder: (context, value) =>
                Text(_exceptionLabel(l10n, value)),
            options: [
              for (final value in abilityLookExceptionsOf(info))
                ShadOption(
                  value: value,
                  child: Text(_exceptionLabel(l10n, value)),
                ),
            ],
            onChanged: (value) {
              if (value == null) return;
              preferences.setAbilityLookException(key, value.name);
            },
          ),
          const SizedBox(width: 4),
          ShadTooltip(
            builder: (context) => Text(l10n.abilityLookRemoveException),
            child: ShadIconButton.ghost(
              key: ValueKey('ability-look-remove-$key'),
              width: 32,
              height: 32,
              foregroundColor: theme.mutedForeground,
              onPressed: () => preferences.setAbilityLookException(key, null),
              icon: const Icon(LucideIcons.x, size: 16),
            ),
          ),
        ],
      ),
    );
  }
}
