// ignore_for_file: prefer_const_constructors

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/widgets/asset_svg.dart';
import 'package:icarus/widgets/touch/canvas.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/svg_height_view_cone.dart';
import 'package:icarus/providers/svg_height_runtime_provider.dart';
import 'package:icarus/widgets/editor_operation_scope.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/providers/ability_bar_provider.dart';
import 'package:icarus/providers/canvas_resize_provider.dart';
import 'package:icarus/providers/canvas_selection_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/placement_center_provider.dart';
import 'package:icarus/providers/screen_zoom_provider.dart';
import 'package:icarus/providers/transition_provider.dart';

import 'package:icarus/widgets/dot_painter.dart';
import 'package:icarus/widgets/canonical_map_artwork.dart';
import 'package:icarus/widgets/canvas_coordinates.dart';
import 'package:icarus/widgets/caption_card.dart';
import 'package:icarus/widgets/caption_markers.dart';
import 'package:icarus/widgets/canvas_selection_layer.dart';
import 'package:icarus/widgets/drawing_painter.dart';
import 'package:icarus/widgets/draggable_widgets/placed_widget_builder.dart';
import 'package:icarus/widgets/delete_area.dart';
import 'package:icarus/widgets/hovered_map_item_name_card.dart';
import 'package:icarus/widgets/lineup_control_buttons.dart';
import 'package:icarus/view_cone/near_view.dart';
import 'package:icarus/widgets/page_transition_overlay.dart';
import 'package:icarus/widgets/image_drop_target.dart';
import 'package:icarus/widgets/line_up_placement_editor.dart';
import 'package:icarus/widgets/line_up_placer.dart';
import 'package:icarus/widgets/map_door_layer.dart';
import 'package:icarus/widgets/map_floor_clip.dart';
import 'package:icarus/widgets/map_svg_color_mapper.dart';
import 'package:icarus/view_cone/cone_coverage.dart';
import 'package:icarus/widgets/strategy_presence.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

class InteractiveMap extends ConsumerStatefulWidget {
  const InteractiveMap({
    super.key,
    this.dotsBeyondMap = false,
    this.touch,
  });

  /// Draws the dot grid past the map's own box, across the whole view at any
  /// zoom. For a preview, where nothing is placed and the box's edge only
  /// looks like a gap; the editor keeps the edge, which says where content
  /// can go.
  final bool dotsBeyondMap;
  final TouchInput? touch;

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _InteractiveMapState();
}

class _InteractiveMapState extends ConsumerState<InteractiveMap>
    with CanvasCoordinates {
  final controller = TransformationController();
  Size? _lastViewportSize;
  Size? _lastPlayAreaSize;
  bool? _lastIsAttack;
  bool _placementCenterUpdateScheduled = false;
  bool _zoomSyncScheduled = false;
  double? _pendingZoom;

  void _scheduleZoomSync() {
    _pendingZoom = controller.value.getMaxScaleOnAxis();
    if (_zoomSyncScheduled) return;
    _zoomSyncScheduled = true;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _zoomSyncScheduled = false;
      if (!mounted || _pendingZoom == null) return;

      final nextZoom = _pendingZoom == 0 ? 1.0 : _pendingZoom!;
      _pendingZoom = null;
      final currentZoom = ref.read(screenZoomProvider);
      if ((currentZoom - nextZoom).abs() < 0.0001) return;
      ref.read(screenZoomProvider.notifier).updateZoom(nextZoom);
    });
  }

  Offset _clampToWorld(Offset value, CoordinateSystem coordinateSystem) {
    const double edgePadding = 10.0;
    final double maxX = coordinateSystem.worldNormalizedWidth - edgePadding;
    final double maxY = coordinateSystem.normalizedHeight - edgePadding;
    return Offset(
      value.dx.clamp(edgePadding, maxX).toDouble(),
      value.dy.clamp(edgePadding, maxY).toDouble(),
    );
  }

  void _updatePlacementCenter({
    required double viewportWidth,
    required double viewportHeight,
    required CoordinateSystem coordinateSystem,
  }) {
    final sceneCenter =
        controller.toScene(Offset(viewportWidth / 2, viewportHeight / 2));
    final sideCenter = coordinateSystem.screenToCoordinate(sceneCenter);
    final normalizedCenter = coordinateSystem.positionFromSide(
      sidePosition: sideCenter,
      reflectionOffset: Offset.zero,
      isAttack: ref.read(mapProvider).isAttack,
    );
    ref
        .read(placementCenterProvider.notifier)
        .updateCenter(_clampToWorld(normalizedCenter, coordinateSystem));
  }

  void _schedulePlacementCenterUpdate({
    required double viewportWidth,
    required double viewportHeight,
    required CoordinateSystem coordinateSystem,
  }) {
    if (_placementCenterUpdateScheduled) return;
    _placementCenterUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _placementCenterUpdateScheduled = false;
      if (!mounted) return;
      _updatePlacementCenter(
        viewportWidth: viewportWidth,
        viewportHeight: viewportHeight,
        coordinateSystem: coordinateSystem,
      );
    });
  }

  /// The page's view cones, painted together on the map art.
  final _cones = ConeCoverage();

  late final _near = NearView(controller);

  @override
  void initState() {
    super.initState();
    controller.addListener(_scheduleZoomSync);
  }

  @override
  void dispose() {
    controller.removeListener(_scheduleZoomSync);
    _near.dispose();
    controller.dispose();
    _cones.dispose();
    super.dispose();
  }

  /// The painted floor, which the revealed map is clipped to once; null
  /// until the map's height model loads (no height cones show before it
  /// does).
  Path? _revealedFloor(bool isAttack) {
    final map = ref.watch(mapProvider).currentMap;
    final model =
        ref.watch(svgHeightRuntimeProvider(map)).asData?.value?.model(isAttack);
    if (model == null) return null;
    return SvgHeightMapTransform.forMap(map)
        .floorOnScreen(model, isAttack: isAttack);
  }

  @override
  Widget build(BuildContext context) {
    // A drag of the selection moves the cones without a new layout.
    ref.listen(canvasGroupDragProvider, (_, __) => _cones.moved());
    bool isAttack = ref.watch(mapProvider).isAttack;
    final canEditPages = ref.watch(
      currentStrategyCapabilitiesProvider.select(
        (capabilities) => capabilities.canEditPages,
      ),
    );
    final transitionPresentation = ref.watch(
      transitionProvider.select(
        (state) => (
          hideView: state.hideView,
          active: state.active,
          phase: state.phase,
        ),
      ),
    );
    final viewOnly = ref.watch(isViewOnlyStrategyProvider);
    final isLineUpMode = ref.watch(
      interactionStateProvider.select((state) => state.isLineUpMode),
    );
    final showCaptionMarkers = !transitionPresentation.hideView &&
        !transitionPresentation.active &&
        !isLineUpMode &&
        ref.watch(
          appPreferencesProvider.select((p) => p.showCaptions),
        );
    final double sideBarWidth =
        viewOnly || widget.touch != null ? 0 : Settings.sideBarReservedWidth;
    final effectivePalette = ref.watch(effectiveMapThemePaletteProvider);
    final mapColorMapper = MapSvgColorMapper.forPalette(effectivePalette);

    String assetName =
        'assets/maps/${Maps.mapNames[ref.watch(mapProvider).currentMap]}_map${isAttack ? "" : "_defense"}.svg';
    String barrierAssetName =
        'assets/maps/${Maps.mapNames[ref.watch(mapProvider).currentMap]}_spawn_walls.svg';
    String calloutsAssetName =
        'assets/maps/${Maps.mapNames[ref.watch(mapProvider).currentMap]}_call_outs${isAttack ? "" : "_defense"}.svg';
    String ultOrbsAssetName =
        'assets/maps/${Maps.mapNames[ref.watch(mapProvider).currentMap]}_ult_orbs.svg';

    return LayoutBuilder(
      builder: (context, constraints) {
        final double height = constraints.maxHeight;
        final double worldWidth = height * (16 / 9);
        final Size playAreaSize = Size(worldWidth, height);
        final coordinateSystem = layOutCoordinates(playAreaSize);
        final double viewportWidth = (constraints.maxWidth - sideBarWidth)
            .clamp(0.0, constraints.maxWidth);
        final viewportSize = Size(viewportWidth, height);
        _near.view = viewportSize;
        final dimensionsChanged = _lastViewportSize != viewportSize ||
            _lastPlayAreaSize != playAreaSize;
        final sideChanged = _lastIsAttack != isAttack;
        if (dimensionsChanged) {
          final double currentScale = controller.value.getMaxScaleOnAxis();
          final double safeScale = currentScale == 0 ? 1.0 : currentScale;
          final double centeredOffsetX =
              (viewportWidth - (worldWidth * safeScale)) / 2;
          final double centeredOffsetY = (height - (height * safeScale)) / 2;
          final matrix = Matrix4.identity()
            ..scaleByDouble(safeScale, safeScale, safeScale, 1);
          matrix.translateByDouble(
              centeredOffsetX / safeScale, centeredOffsetY / safeScale, 0, 1);
          final previous = _lastViewportSize;
          if (widget.touch != null &&
              previous != null &&
              previous.height > 0 &&
              safeScale > 1) {
            final centre = controller.toScene(previous.center(Offset.zero));
            controller.value = touchTransform(
                viewportSize,
                playAreaSize,
                viewportSize.center(Offset.zero),
                centre * (height / previous.height),
                safeScale);
          } else {
            controller.value = matrix;
          }
          _lastViewportSize = viewportSize;
          _lastPlayAreaSize = playAreaSize;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            ref.read(canvasResizeProvider.notifier).increment();
          });
        }
        if (dimensionsChanged || sideChanged) {
          _schedulePlacementCenterUpdate(
            viewportWidth: viewportWidth,
            viewportHeight: height,
            coordinateSystem: coordinateSystem,
          );
        }
        _lastIsAttack = isAttack;
        final double mapWidth = height * coordinateSystem.mapAspectRatio;
        final double mapLeft = (worldWidth - mapWidth) / 2;

        void viewChanged() {
          ref.read(screenZoomProvider.notifier).updateZoom(
                controller.value.getMaxScaleOnAxis(),
              );
          _updatePlacementCenter(
            viewportWidth: viewportWidth,
            viewportHeight: height,
            coordinateSystem: coordinateSystem,
          );
        }

        Widget viewport({required Widget child}) {
          if (widget.touch case final input?) {
            return TouchCanvas(
              input: input,
              viewport: viewportSize,
              enabled: canEditPages && !transitionPresentation.active,
              controller: controller,
              onViewChanged: viewChanged,
              child: child,
            );
          }
          return InteractiveViewer(
            transformationController: controller,
            constrained: false,
            alignment: Alignment.topLeft,
            minScale: 1.0,
            maxScale: Settings.canvasMaxZoom,
            onInteractionUpdate: (_) => viewChanged(),
            onInteractionEnd: (_) => viewChanged(),
            child: child,
          );
        }

        return Row(
          children: [
            SizedBox(
              width: viewportWidth,
              height: height,
              child: Container(
                width: viewportWidth,
                height: height,
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment.center,
                    radius: 1.5,
                    colors: [
                      Settings.tacticalVioletTheme.card,
                      ShadTheme.of(context).colorScheme.background,
                    ],
                  ),
                ),
                child: ImageDropTarget(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: viewport(
                          child: EditorCanvasRegion(
                            child: Consumer(
                              builder: (context, ref, child) =>
                                  CanvasSelectionLayer(
                                view: () => Rect.fromPoints(
                                  controller.toScene(Offset.zero),
                                  controller.toScene(
                                    viewportSize.bottomRight(Offset.zero),
                                  ),
                                ),
                                enabled: widget.touch == null &&
                                    canEditPages &&
                                    !transitionPresentation.active &&
                                    !ref.watch(interactionStateProvider.select(
                                        (state) => state.takesCanvasDrags)),
                                child: child!,
                              ),
                              child: MapFloor(
                                map: ref.watch(mapProvider).currentMap,
                                isAttack: isAttack,
                                child: SizedBox(
                                  width: worldWidth,
                                  height: height,
                                  child: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      // A map box narrower than the view
                                      // leaves strips either side; this
                                      // grid runs a box's width past each.
                                      if (widget.dotsBeyondMap)
                                        Positioned(
                                          left: -worldWidth,
                                          top: 0,
                                          width: worldWidth * 3,
                                          height: height,
                                          child: const IgnorePointer(
                                            child: RepaintBoundary(
                                              child: DotGrid(
                                                followsEditorZoom: true,
                                              ),
                                            ),
                                          ),
                                        ),
                                      Positioned.fill(
                                        child: GestureDetector(
                                          behavior: HitTestBehavior.translucent,
                                          onTap: () {
                                            ref
                                                .read(
                                                    abilityBarProvider.notifier)
                                                .updateData(null);
                                          },
                                          child: widget.dotsBeyondMap
                                              ? const SizedBox.expand()
                                              : Padding(
                                                  padding:
                                                      const EdgeInsets.all(4.0),
                                                  child: RepaintBoundary(
                                                    child: PaintedNearView(
                                                      near: _near,
                                                      at: const Offset(4, 4),
                                                      child: const DotGrid(
                                                          followsEditorZoom:
                                                              true),
                                                    ),
                                                  ),
                                                ),
                                        ),
                                      ),
                                      Positioned(
                                        left: mapLeft,
                                        top: 0,
                                        width: mapWidth,
                                        height: height,
                                        child: GestureDetector(
                                          behavior: HitTestBehavior.translucent,
                                          onTap: () {
                                            ref
                                                .read(
                                                    abilityBarProvider.notifier)
                                                .updateData(null);
                                          },
                                          child: RepaintBoundary(
                                            child: PaintedNearView(
                                              near: _near,
                                              at: Offset(mapLeft, 0),
                                              child: CanonicalMapArtwork(
                                                map: ref
                                                    .watch(mapProvider)
                                                    .currentMap,
                                                isAttack: isAttack,
                                                child: AssetSvg(
                                                  assetName,
                                                  colorMapper: mapColorMapper,
                                                  semanticsLabel: context.l10n
                                                      .strategyViewMapSemanticLabel,
                                                  fit: BoxFit.contain,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      // View cones: the map as they reveal it,
                                      // shown wherever one reaches.
                                      Positioned.fill(
                                        child: IgnorePointer(
                                          child: RepaintBoundary(
                                            child: ConeCoverageLayer(
                                              coverage: _cones,
                                              near: _near,
                                              floor: _revealedFloor(isAttack),
                                              opacity: ref.watch(
                                                    appPreferencesProvider
                                                        .select(
                                                      (preferences) =>
                                                          preferences
                                                              .viewConeOpacity,
                                                    ),
                                                  ) *
                                                  (isLineUpMode ? 0.2 : 1.0),
                                              child: Stack(
                                                children: [
                                                  Positioned(
                                                    left: mapLeft,
                                                    top: 0,
                                                    width: mapWidth,
                                                    height: height,
                                                    child: PaintedNearView(
                                                      near: _near,
                                                      at: Offset(mapLeft, 0),
                                                      child:
                                                          CanonicalMapArtwork(
                                                        map: ref
                                                            .watch(mapProvider)
                                                            .currentMap,
                                                        isAttack: isAttack,
                                                        child: AssetSvg(
                                                          assetName,
                                                          colorMapper:
                                                              MapSvgColorMapper
                                                                  .revealed(
                                                                      effectivePalette),
                                                          fit: BoxFit.contain,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (ref
                                          .watch(mapProvider)
                                          .showSpawnBarrier)
                                        Positioned(
                                          left: mapLeft,
                                          top: 0,
                                          width: mapWidth,
                                          height: height,
                                          child: Transform.flip(
                                            flipX: !isAttack,
                                            flipY: !isAttack,
                                            child: AssetSvg(
                                              barrierAssetName,
                                              semanticsLabel: context.l10n
                                                  .strategyViewBarrierSemanticLabel,
                                              fit: BoxFit.contain,
                                            ),
                                          ),
                                        ),
                                      if (ref
                                          .watch(mapProvider)
                                          .showRegionNames)
                                        Positioned(
                                          left: mapLeft,
                                          top: 0,
                                          width: mapWidth,
                                          height: height,
                                          child: AssetSvg(
                                            calloutsAssetName,
                                            semanticsLabel: context.l10n
                                                .strategyViewCalloutsSemanticLabel,
                                            fit: BoxFit.contain,
                                          ),
                                        ),
                                      if (ref.watch(mapProvider).showUltOrbs)
                                        Positioned(
                                          left: mapLeft,
                                          top: 0,
                                          width: mapWidth,
                                          height: height,
                                          child: Transform.flip(
                                            flipX: !isAttack,
                                            flipY: !isAttack,
                                            child: AssetSvg(
                                              ultOrbsAssetName,
                                              semanticsLabel: context.l10n
                                                  .strategyViewUltOrbsSemanticLabel,
                                              fit: BoxFit.contain,
                                            ),
                                          ),
                                        ),
                                      Positioned.fill(
                                        child: IgnorePointer(
                                          ignoring: widget.touch != null,
                                          child: const RepaintBoundary(
                                              child: MapDoorLayer()),
                                        ),
                                      ),
                                      Positioned.fill(
                                        // PlacedWidgetBuilder keeps a viewer's
                                        // pointer off everything but lineups.
                                        child: ExcludeFocus(
                                          excluding: !canEditPages,
                                          child: transitionPresentation.hideView
                                              ? SizedBox.shrink()
                                              : Opacity(
                                                  opacity:
                                                      isLineUpMode ? 0.2 : 1.0,
                                                  child: ConeCoverageScope(
                                                      coverage: _cones,
                                                      child:
                                                          PlacedWidgetBuilder(
                                                        touch: widget.touch !=
                                                            null,
                                                      )),
                                                ),
                                        ),
                                      ),
                                      if (showCaptionMarkers)
                                        Positioned.fill(
                                          child: RepaintBoundary(
                                            child: CaptionMarkers(
                                              transformation: controller,
                                            ),
                                          ),
                                        ),
                                      Positioned(
                                        left: mapLeft,
                                        top: 0,
                                        width: mapWidth,
                                        height: height,
                                        child: MissingMapNotice(assetName),
                                      ),
                                      Positioned.fill(
                                        child: transitionPresentation.active
                                            ? RepaintBoundary(
                                                child: ConeCoverageScope(
                                                    coverage: _cones,
                                                    child:
                                                        PageTransitionOverlay()),
                                              )
                                            : SizedBox.shrink(),
                                      ),
                                      Positioned.fill(
                                        child: transitionPresentation
                                                    .hideView &&
                                                transitionPresentation.phase ==
                                                    PageTransitionPhase
                                                        .preparing
                                            ? ConeCoverageScope(
                                                coverage: _cones,
                                                child: TemporaryWidgetBuilder())
                                            : SizedBox.shrink(),
                                      ),
                                      Positioned.fill(
                                        // Nested Consumer so the per-frame fade-in
                                        // progress only rebuilds the drawing layer.
                                        child: Consumer(
                                          builder: (context, ref, _) {
                                            final transitionOpacity = ref.watch(
                                              drawingsTransitionOpacityProvider,
                                            );
                                            final lineUpOpacity =
                                                isLineUpMode ? 0.2 : 1.0;
                                            return IgnorePointer(
                                              key: const ValueKey(
                                                'strategy-canvas-drawing-editor',
                                              ),
                                              ignoring: widget.touch != null ||
                                                  !canEditPages,
                                              child: Opacity(
                                                opacity: transitionOpacity *
                                                    lineUpOpacity,
                                                child: Transform.flip(
                                                    flipX: !isAttack,
                                                    flipY: !isAttack,
                                                    child:
                                                        InteractivePainter()),
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                      if (ref.watch(interactionStateProvider
                                          .select((state) =>
                                              state ==
                                              InteractionState.lineUpPlacing)))
                                        Positioned.fill(
                                          child: IgnorePointer(
                                            ignoring: !canEditPages,
                                            child: const LineupPositionWidget(),
                                          ),
                                        ),
                                      if (ref.watch(interactionStateProvider
                                          .select((state) =>
                                              state ==
                                              InteractionState.lineUpEditing)))
                                        Positioned.fill(
                                          child: IgnorePointer(
                                            ignoring: !canEditPages,
                                            child:
                                                const LineUpPlacementEditor(),
                                          ),
                                        ),
                                      Positioned.fill(
                                        child: RepaintBoundary(
                                          child: RemoteCursorsLayer(
                                            coordinateSystem: coordinateSystem,
                                            isAttack: isAttack,
                                          ),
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
                      Positioned(
                        top: 0,
                        right: 0,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const HoveredMapItemNameCard(),
                            if (!viewOnly && widget.touch == null)
                              CanvasChrome(
                                child: IgnorePointer(
                                  ignoring: !canEditPages,
                                  child: const DeleteArea(),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Align(
                        alignment: Alignment.bottomRight,
                        child: IgnorePointer(
                          ignoring: !canEditPages,
                          child: const LineupControlButtons(),
                        ),
                      ),
                      Positioned.fill(
                        child: CaptionCardLayer(transformation: controller),
                      ),
                      // Watches the pointer without taking it from anything.
                      Positioned.fill(
                        child: PresenceCursorReporter(
                          transformationController: controller,
                          coordinateSystem: coordinateSystem,
                          isAttack: isAttack,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SizedBox(
              width: sideBarWidth,
              height: height,
            ),
          ],
        );
      },
    );
  }
}
