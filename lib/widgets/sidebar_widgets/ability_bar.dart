import 'package:icarus/widgets/draggable_widgets/ability/ability_look.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_widget_factory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/providers/ability_bar_provider.dart';
import 'package:icarus/providers/hovered_map_item_name_provider.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/screen_zoom_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/team_provider.dart';
import 'package:icarus/services/app_assets.dart';
import 'package:icarus/widgets/draggable_widgets/zoom_transform.dart';
import 'package:icarus/widgets/loading_spinner.dart';

class AbiilityBar extends ConsumerWidget {
  const AbiilityBar({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(abilityBarProvider) == null) //
      return const SizedBox.shrink();
    final mapScale = Maps.mapScale[ref.watch(mapProvider).currentMap] ?? 1;

    AgentData activeAgent = ref.watch(abilityBarProvider)!;
    // A pinned landing already has its ability; only an agent can be dropped.
    final isLandingPinned = ref.watch(
      lineUpProvider
          .select((state) => state.placement?.pinnedLandingId != null),
    );
    final bar = Container(
      width: 90,
      height: (activeAgent.abilities.length * 71),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          stops: const [0.0, 0.75, 1.0],
          colors: [
            Settings.tacticalVioletTheme.card,
            Settings.tacticalVioletTheme.card,
            Color.lerp(Settings.tacticalVioletTheme.card, Colors.black, 0.5)!,
          ],
        ),
        borderRadius: const BorderRadius.horizontal(
          left: Radius.circular(24),
        ),
        border: Border(
          left: BorderSide(
            strokeAlign: BorderSide.strokeAlignOutside,
            color: Settings.tacticalVioletTheme.border,
            width: 1,
          ),
          top: BorderSide(
            strokeAlign: BorderSide.strokeAlignOutside,
            color: Settings.tacticalVioletTheme.border,
            width: 1,
          ),
          bottom: BorderSide(
            strokeAlign: BorderSide.strokeAlignOutside,
            color: Settings.tacticalVioletTheme.border,
            width: 1,
          ),
        ),
        boxShadow: const [
          Settings.cardForegroundBackdrop,
        ],
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          ...List.generate(
            activeAgent.abilities.length,
            (index) {
              final ability = activeAgent.abilities[index];
              return Draggable<AbilityInfo>(
                data: ability,
                onDragStarted: () {
                  clearHoveredMapItemNameIfCurrent(ref, ability.name);
                  if (ref.read(interactionStateProvider) ==
                          InteractionState.drawing ||
                      ref.read(interactionStateProvider) ==
                          InteractionState.erasing) {
                    ref
                        .read(interactionStateProvider.notifier)
                        .update(InteractionState.navigation);
                  }
                },
                dragAnchorStrategy: (draggable, context, position) {
                  final info = draggable.data as AbilityInfo;

                  double scaleFactor = CoordinateSystem.instance.scaleFactor *
                      ref.read(screenZoomProvider);

                  double abilitySize =
                      ref.read(strategySettingsProvider).abilitySize;
                  return info.abilityData!
                      .getAnchorPoint(
                          mapScale: mapScale, abilitySize: abilitySize)
                      .scale(scaleFactor, scaleFactor);
                },
                feedback: Opacity(
                  opacity: Settings.feedbackOpacity,
                  child: ZoomTransform(
                    child: ability.abilityData!.createWidget(
                      id: null,
                      isAlly: ref.watch(teamProvider),
                      mapScale: mapScale,
                      visualState: placedAbilityLook(
                        ability,
                        ref.watch(appPreferencesProvider),
                        isLanding: ref.watch(interactionStateProvider) ==
                            InteractionState.lineUpPlacing,
                      ),
                      rangeOpacityPercent: placedAbilityRangeOpacity(
                        ability,
                        ref.watch(appPreferencesProvider),
                        isLanding: ref.watch(interactionStateProvider) ==
                            InteractionState.lineUpPlacing,
                      ),
                    ),
                  ),
                ),

                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  onEnter: (_) {
                    ref.read(hoveredMapItemNameProvider.notifier).state =
                        ability.name;
                  },
                  onExit: (_) {
                    clearHoveredMapItemNameIfCurrent(ref, ability.name);
                  },
                  child: InkWell(
                    mouseCursor: SystemMouseCursors.click,
                    onTap: () {},
                    child: Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: SizedBox(
                        height: 55,
                        width: 55,
                        child: AbilityBarIcon(ability.iconPath),
                      ),
                    ),
                  ),
                ),
                onDraggableCanceled: (velocity, offset) {
                },
              );
            },
          )
        ],
      ),
    );
    if (!isLandingPinned) return bar;
    return IgnorePointer(
      key: const ValueKey('ability-bar-disabled'),
      child: Opacity(opacity: 0.4, child: bar),
    );
  }
}

/// An ability's icon in the bar. A read that can't reach the asset waits for
/// it (see [appAssets]), so with no connection the slot would sit empty and
/// look broken. While the icon is waiting the slot spins instead.
class AbilityBarIcon extends StatelessWidget {
  const AbilityBarIcon(this.iconPath, {super.key});

  final String iconPath;

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      iconPath,
      frameBuilder: (context, child, frame, _) {
        if (frame != null) return child;
        return ValueListenableBuilder(
          valueListenable: appAssets.missing,
          builder: (context, missing, _) {
            if (!missing.contains(iconPath)) return child;
            return Center(
              child: SizedBox.square(
                dimension: 20,
                child: LoadingSpinner(
                  strokeWidth: 2,
                  color: Settings.tacticalVioletTheme.mutedForeground,
                ),
              ),
            );
          },
        );
      },
    );
  }
}
