import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/strategy/local_library_view.dart';
import 'package:icarus/const/custom_icons.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/widgets/map_tile.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:icarus/providers/strategy_opening_provider.dart';

class MapSelector extends ConsumerStatefulWidget {
  const MapSelector({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _MapSelectorState();
}

class _MapSelectorState extends ConsumerState<MapSelector>
    with SingleTickerProviderStateMixin {
  static const double _cardHeight = 65;
  static const double _outerRadius = 12;
  static const double _innerGap = 4;
  static const double _innerRadius = _outerRadius - _innerGap;
  static const double _borderWidth = 1;
  static const double _sideToggleWidth = 66;
  // Sized from the contents so the gap on the right of the side toggle equals
  // the gap on the left of the map tile.
  static const double _cardWidth = 2 * _borderWidth +
      2 * _innerGap +
      MapTile.width +
      _innerGap +
      _sideToggleWidth;

  final OverlayPortalController _controller = OverlayPortalController();
  final _link = LayerLink();
  bool _isOpen = false;

  /// How far above its resting place the list starts, so it drops in from
  /// under the picker.
  static const double _dropDistance = 12;

  // The list drops in and fades in at full size; closing runs the same
  // motion back, faster, starting fast (DESIGN.md: reverse curves take
  // easeOut.flipped).
  late final AnimationController _drop;
  late final Animation<double> _shown;

  @override
  void initState() {
    super.initState();
    _drop = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
      reverseDuration: const Duration(milliseconds: 150),
    );
    _shown = CurvedAnimation(
      parent: _drop,
      curve: Settings.easeOut,
      reverseCurve: Settings.easeOut.flipped,
    );
  }

  @override
  void dispose() {
    _drop.dispose();
    super.dispose();
  }

  void _closePortal() {
    setState(() => _isOpen = false);
    // Hide the overlay once the list is gone, unless it was opened again
    // meanwhile.
    _drop.reverse().whenCompleteOrCancel(() {
      if (mounted && !_isOpen) _controller.hide();
    });
  }

  void _openPortal() {
    _controller.show();
    setState(() => _isOpen = true);
    _drop.forward();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(strategyOpeningProvider, (_, opening) {
      if (opening != null && _isOpen) _closePortal();
    });
    final MapValue currentMap = ref.watch(mapProvider).currentMap;
    final changesEveryPage = ref.watch(currentStrategyCapabilitiesProvider
        .select((capabilities) => capabilities.canChangeEveryPage));
    final List<MapValue> availableMaps = Maps.mapNames.keys
        .where((mapValue) => Maps.availableMaps.contains(mapValue))
        .toList()
      ..sort(
        (a, b) => Maps.mapNames[a]!.toLowerCase().compareTo(
              Maps.mapNames[b]!.toLowerCase(),
            ),
      );
    final List<MapValue> outOfRotationMaps = Maps.outofplayMaps.toList()
      ..sort(
        (a, b) => Maps.mapNames[a]!.toLowerCase().compareTo(
              Maps.mapNames[b]!.toLowerCase(),
            ),
      );

    return CompositedTransformTarget(
      link: _link,
      child: Container(
        decoration: BoxDecoration(
          color: Settings.tacticalVioletTheme.card,
          borderRadius: const BorderRadius.all(Radius.circular(_outerRadius)),
          border: Border.all(
            color: Settings.tacticalVioletTheme.border,
            width: _borderWidth,
          ),
        ),
        width: _cardWidth,
        height: _cardHeight,
        child: Padding(
          padding: const EdgeInsets.all(_innerGap),
          child: Row(
            children: [
              OverlayPortal(
                controller: _controller,
                overlayChildBuilder: (context) {
                  return CompositedTransformFollower(
                    link: _link,
                    targetAnchor: Alignment.bottomLeft,
                    child: Align(
                      alignment: AlignmentDirectional.topStart,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: IgnorePointer(
                          ignoring: !_isOpen,
                          child: FadeTransition(
                            opacity: _shown,
                            child: AnimatedBuilder(
                              animation: _shown,
                              builder: (context, child) => Transform.translate(
                                offset: Offset(
                                  0,
                                  -_dropDistance * (1 - _shown.value),
                                ),
                                child: child,
                              ),
                              child: Container(
                                height: 500,
                                width: 260,
                                decoration: BoxDecoration(
                                  color: Settings.tacticalVioletTheme.card,
                                  borderRadius: const BorderRadius.all(
                                    Radius.circular(10),
                                  ),
                                  border: Border.all(
                                    color: Settings.tacticalVioletTheme.border,
                                    width: 2,
                                  ),
                                ),
                                child: ClipRRect(
                                  clipBehavior: Clip.antiAlias,
                                  borderRadius: const BorderRadius.all(
                                    Radius.circular(10),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: [
                                      Expanded(
                                        child: ListView.separated(
                                          padding:
                                              const EdgeInsets.all(_innerGap),
                                          itemCount: availableMaps.length +
                                              outOfRotationMaps.length +
                                              1,
                                          separatorBuilder: (_, __) =>
                                              const SizedBox(height: _innerGap),
                                          itemBuilder: (context, index) {
                                            if (index < availableMaps.length) {
                                              final mapValue =
                                                  availableMaps[index];
                                              final mapName =
                                                  Maps.mapNames[mapValue]!;
                                              return MapTile(
                                                name: mapName,
                                                borderRadius: _innerRadius,
                                                onTap: () {
                                                  ref
                                                      .read(
                                                          mapProvider.notifier)
                                                      .updateMap(mapValue);
                                                  ref
                                                      .read(strategyProvider
                                                          .notifier)
                                                      .setUnsaved();
                                                  _closePortal();
                                                },
                                              );
                                            }

                                            if (index == availableMaps.length) {
                                              return Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 8,
                                                  vertical: 5,
                                                ),
                                                child: Text(
                                                  context.l10n
                                                      .mapSelectorOutOfRotation,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w500,
                                                    color: Color.fromARGB(
                                                      255,
                                                      160,
                                                      160,
                                                      160,
                                                    ),
                                                  ),
                                                  textAlign: TextAlign.center,
                                                ),
                                              );
                                            }

                                            final mapValue = outOfRotationMaps[
                                                index -
                                                    availableMaps.length -
                                                    1];
                                            final mapName =
                                                Maps.mapNames[mapValue]!;
                                            return MapTile(
                                              name: mapName,
                                              borderRadius: _innerRadius,
                                              onTap: () {
                                                ref
                                                    .read(mapProvider.notifier)
                                                    .updateMap(mapValue);
                                                ref
                                                    .read(strategyProvider
                                                        .notifier)
                                                    .setUnsaved();
                                                _closePortal();
                                              },
                                            );
                                          },
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
                child: MapTile(
                  name: Maps.mapNames[currentMap]!,
                  borderRadius: _innerRadius,
                  onTap: () {
                    if (!changesEveryPage) return;
                    if (!_isOpen) {
                      _openPortal();
                    } else {
                      _closePortal();
                    }
                  },
                ),
              ),
              const SizedBox(width: _innerGap),
              const _SideToggle(
                width: _sideToggleWidth,
                height: _cardHeight - 2 * (_borderWidth + _innerGap),
                borderRadius: _innerRadius,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Flips the side the map is drawn from. A click applies to every page;
/// Shift+click applies to this page only, which is how a strategy becomes
/// mixed. When it is mixed, a dot warns that a plain click will unify it.
class _SideToggle extends ConsumerWidget {
  const _SideToggle({
    required this.width,
    required this.height,
    required this.borderRadius,
  });

  final double width;
  final double height;
  final double borderRadius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isAttack = ref.watch(mapProvider.select((state) => state.isAttack));
    final strategyId =
        ref.watch(strategyProvider.select((state) => state.strategyId));
    final library = ref.watch(localLibraryViewProvider);

    return ValueListenableBuilder(
      valueListenable: library.mixesSides(strategyId),
      builder: (context, bool mixed, _) {
        final l10n = context.l10n;
        final tooltip = !mixed
            ? l10n.mapSelectorSideTooltip
            : isAttack
                ? l10n.mapSelectorSideTooltipMixedToDefense
                : l10n.mapSelectorSideTooltipMixedToAttack;

        // A Shad button, not an InkWell: ShadTooltip only follows hover
        // through Shad's own buttons.
        return ShadTooltip(
          builder: (context) => Text(tooltip),
          child: ShadButton.ghost(
            width: width,
            height: height,
            padding: EdgeInsets.zero,
            hoverBackgroundColor: Colors.white.withValues(alpha: 0.08),
            decoration: ShadDecoration(
              border: ShadBorder.all(
                radius: BorderRadius.circular(borderRadius),
              ),
            ),
            onPressed: () {
              ref.read(strategyProvider.notifier).switchSide(
                    allPages: ref
                            .read(currentStrategyCapabilitiesProvider)
                            .canChangeEveryPage &&
                        !HardwareKeyboard.instance.isShiftPressed,
                  );
            },
            child: SizedBox(
              width: width,
              height: height,
              child: Stack(
                // Fill the toggle so the column centres in the box, not in
                // the width of its own label.
                fit: StackFit.expand,
                children: [
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        isAttack ? CustomIcons.sword : LucideIcons.shield,
                        size: 20,
                        color: isAttack ? Colors.redAccent : Colors.blueAccent,
                      ),
                      Text(
                        isAttack
                            ? l10n.mapSelectorAttack
                            : l10n.mapSelectorDefense,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                  if (mixed)
                    const Positioned(
                      top: 6,
                      right: 6,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.orangeAccent,
                          shape: BoxShape.circle,
                        ),
                        child: SizedBox(width: 6, height: 6),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
