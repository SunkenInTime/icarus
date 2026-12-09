
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/traversal_speed.dart';
import 'package:icarus/providers/canvas_selection_provider.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/pen_provider.dart';
import 'package:icarus/widgets/cursor_circle.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

final visualPositionProvider = StateProvider<Offset?>((ref) {
  return null;
});

class InteractivePainter extends ConsumerStatefulWidget {
  const InteractivePainter({
    super.key,
    this.mapScaleOverride,
    this.isAttackOverride,
  });

  final double? mapScaleOverride;
  final bool? isAttackOverride;

  @override
  ConsumerState<ConsumerStatefulWidget> createState() =>
      _InteractivePainterState();
}

class _InteractivePainterState extends ConsumerState<InteractivePainter> {
  Size? _previousSize;

  @override
  void initState() {
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    CoordinateSystem coordinateSystem = CoordinateSystem.instance;

    if (!coordinateSystem.isScreenshot &&
        _previousSize != coordinateSystem.effectiveSize) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // During screenshots we already rebuild paths explicitly; avoid racing with capture
        if (!mounted) return;
        if (!coordinateSystem.isScreenshot &&
            _previousSize != coordinateSystem.effectiveSize) {
          ref.read(drawingProvider.notifier).rebuildAllPaths(coordinateSystem);
          _previousSize = coordinateSystem.effectiveSize;
        }
      });
    }
    final penState = ref.watch(penProvider);
    final currentMap =
        ref.watch(mapProvider.select((state) => state.currentMap));
    final double mapScale =
        widget.mapScaleOverride ?? (Maps.mapScale[currentMap] ?? 1.0);
    final bool isAttack = widget.isAttackOverride ??
        ref.watch(mapProvider.select((state) => state.isAttack));

    final currentInteractionState = ref.watch(interactionStateProvider);

    bool isNavigating =
        ((currentInteractionState != InteractionState.drawing) &&
            (currentInteractionState != InteractionState.erasing));
    return IgnorePointer(
      ignoring: isNavigating,
      child: RepaintBoundary(
        child: MouseRegion(
          cursor: currentInteractionState == InteractionState.drawing
              ? penState.drawingCursor ?? SystemMouseCursors.precise
              : currentInteractionState == InteractionState.erasing
                  ? SystemMouseCursors.none
                  : SystemMouseCursors.basic,
          onEnter: (event) {
            if (currentInteractionState != InteractionState.erasing) return;
            ref.read(visualPositionProvider.notifier).state =
                event.localPosition;
          },
          onExit: (event) {
            if (currentInteractionState != InteractionState.erasing) return;

            ref.read(visualPositionProvider.notifier).state = null;
          },
          onHover: (event) {
            if (currentInteractionState != InteractionState.erasing) return;

            ref.read(visualPositionProvider.notifier).state =
                event.localPosition;
          },
          child: GestureDetector(
            onPanStart: (details) {
              switch (currentInteractionState) {
                case InteractionState.drawing:
                  switch (penState.penMode) {
                    case PenMode.freeDraw:
                      ref.read(drawingProvider.notifier).startFreeDrawing(
                            details.localPosition,
                            coordinateSystem,
                            penState.color,
                            penState.thickness,
                            penState.isDotted,
                            penState.hasArrow,
                            penState.traversalTimeEnabled,
                            penState.activeTraversalSpeedProfile,
                          );
                    case PenMode.line:
                      ref.read(drawingProvider.notifier).startLine(
                            details.localPosition,
                            coordinateSystem,
                            penState.color,
                            penState.thickness,
                            penState.isDotted,
                            penState.hasArrow,
                            penState.traversalTimeEnabled,
                            penState.activeTraversalSpeedProfile,
                          );
                    case PenMode.square:
                      ref.read(drawingProvider.notifier).startRectangle(
                            details.localPosition,
                            coordinateSystem,
                            penState.color,
                            penState.thickness,
                            penState.isDotted,
                          );
                    case PenMode.ellipse:
                      ref.read(drawingProvider.notifier).startEllipse(
                            details.localPosition,
                            coordinateSystem,
                            penState.color,
                            penState.thickness,
                            penState.isDotted,
                          );
                  }

                case InteractionState.erasing:
                  final normalizedPosition = CoordinateSystem.instance
                      .screenToCoordinate(details.localPosition);
                  ref
                      .read(drawingProvider.notifier)
                      .onErase(normalizedPosition);

                  ref.read(visualPositionProvider.notifier).state =
                      details.localPosition;
                default:
              }
            },

            onPanUpdate: (details) {
              switch (currentInteractionState) {
                case InteractionState.drawing:
                  switch (penState.penMode) {
                    case PenMode.freeDraw:
                      ref.read(drawingProvider.notifier).updateFreeDrawing(
                          details.localPosition, coordinateSystem);
                    case PenMode.line:
                      ref.read(drawingProvider.notifier).updateCurrentLine(
                            details.localPosition,
                            coordinateSystem,
                          );
                    case PenMode.square:
                      ref.read(drawingProvider.notifier).updateRectangle(
                            details.localPosition,
                            coordinateSystem,
                          );
                    case PenMode.ellipse:
                      ref.read(drawingProvider.notifier).updateEllipse(
                            details.localPosition,
                            coordinateSystem,
                          );
                  }
                case InteractionState.erasing:
                  final normalizedPosition = CoordinateSystem.instance
                      .screenToCoordinate(details.localPosition);
                  ref
                      .read(drawingProvider.notifier)
                      .onErase(normalizedPosition);

                  ref.read(visualPositionProvider.notifier).state =
                      details.localPosition;
                default:
              }
            },
            onPanEnd: (details) {
              switch (currentInteractionState) {
                case InteractionState.drawing:
                  switch (penState.penMode) {
                    case PenMode.freeDraw:
                      ref
                          .read(drawingProvider.notifier)
                          .finishFreeDrawing(null, coordinateSystem);
                    case PenMode.line:
                      ref
                          .read(drawingProvider.notifier)
                          .finishCurrentLine(null, coordinateSystem);
                    case PenMode.square:
                      ref
                          .read(drawingProvider.notifier)
                          .finishRectangle(null, coordinateSystem);
                    case PenMode.ellipse:
                      ref
                          .read(drawingProvider.notifier)
                          .finishEllipse(null, coordinateSystem);
                  }
                case InteractionState.erasing:
                  ref.read(visualPositionProvider.notifier).state = null;
                default:
              }
            },
            child: Stack(
              children: [
                // Committed strokes stay raster-cached in their own
                // RepaintBoundary while an active stroke is being drawn.
                Positioned.fill(
                  child: RepaintBoundary(
                    child: Consumer(
                      builder: (context, ref, _) {
                        final (elements, committedCounter) = ref.watch(
                          drawingProvider.select(
                            (state) => (state.elements, state.committedCounter),
                          ),
                        );
                        // Selected drawings follow a drag of the selection.
                        // This layer is turned with the map on defense, so the
                        // drag's direction turns too.
                        final groupDrag = ref.watch(canvasGroupDragProvider);
                        final shiftedIds = groupDrag?.ids ?? const <String>{};
                        return CustomPaint(
                          painter: DrawingPainter(
                            updateCounter: committedCounter,
                            coordinateSystem: coordinateSystem,
                            elements: elements,
                            currentLine: null,
                            shiftedIds: shiftedIds,
                            shift: isAttack
                                ? groupDrag?.by ?? Offset.zero
                                : -(groupDrag?.by ?? Offset.zero),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                Positioned.fill(
                  child: Consumer(
                    builder: (context, ref, _) {
                      final (currentElement, updateCounter) = ref.watch(
                        drawingProvider.select(
                          (state) =>
                              (state.currentElement, state.updateCounter),
                        ),
                      );
                      if (currentElement == null) {
                        return const SizedBox.shrink();
                      }
                      return CustomPaint(
                        painter: DrawingPainter(
                          updateCounter: updateCounter,
                          coordinateSystem: coordinateSystem,
                          elements: const [],
                          currentLine: currentElement,
                        ),
                      );
                    },
                  ),
                ),
                Consumer(
                  builder: (context, ref, child) {
                    if (currentInteractionState != InteractionState.erasing)
                      return const SizedBox.shrink();

                    final visualPosition = ref.watch(visualPositionProvider);

                    if (visualPosition == null) return const SizedBox.shrink();

                    return Stack(
                      children: [
                        Positioned(
                          left: visualPosition.dx -
                              (coordinateSystem
                                      .scale(Settings.erasingSize * 2) /
                                  2),
                          top: visualPosition.dy -
                              (coordinateSystem
                                      .scale(Settings.erasingSize * 2) /
                                  2),
                          child: IgnorePointer(
                            ignoring: true,
                            child: CursorCircle(
                              size: coordinateSystem
                                  .scale(Settings.erasingSize * 2),
                              ringThickness: 1,
                              gap: 1,
                              ringColor:
                                  Settings.tacticalVioletTheme.destructive,
                              fillColor: Settings
                                  .tacticalVioletTheme.destructive
                                  .withValues(alpha: 0.5),
                            ),
                          ),
                        )
                      ],
                    );
                  },
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: Consumer(
                      builder: (context, ref, _) {
                        final (elements, _) = ref.watch(
                          drawingProvider.select(
                            (state) => (state.elements, state.committedCounter),
                          ),
                        );
                        return TraversalTimeOverlay(
                          coordinateSystem: coordinateSystem,
                          mapScale: mapScale,
                          isAttack: isAttack,
                          elements: elements,
                          currentLine: null,
                        );
                      },
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: Consumer(
                      builder: (context, ref, _) {
                        final (currentElement, _) = ref.watch(
                          drawingProvider.select(
                            (state) =>
                                (state.currentElement, state.updateCounter),
                          ),
                        );
                        if (currentElement == null ||
                            !showsTraversalTime(currentElement)) {
                          return const SizedBox.shrink();
                        }
                        return TraversalTimeOverlay(
                          coordinateSystem: coordinateSystem,
                          mapScale: mapScale,
                          isAttack: isAttack,
                          elements: const [],
                          currentLine: currentElement,
                        );
                      },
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

/// The time each traversal-timed stroke takes to walk, in a card at its
/// end. [isAttack] turns the cards upright on a flipped defense layer.
class TraversalTimeOverlay extends StatelessWidget {
  const TraversalTimeOverlay({
    super.key,
    required this.coordinateSystem,
    required this.mapScale,
    required this.isAttack,
    required this.elements,
    required this.currentLine,
  });

  final CoordinateSystem coordinateSystem;
  final double mapScale;
  final bool isAttack;
  final List<DrawingElement> elements;
  final DrawingElement? currentLine;

  @override
  Widget build(BuildContext context) {
    final cards = <Widget>[
      for (final element in elements)
        if (showsTraversalTime(element))
          _buildTraversalCard(
            element: element,
            coordinateSystem: coordinateSystem,
            mapScale: mapScale,
            isAttack: isAttack,
          ),
      if (currentLine != null && showsTraversalTime(currentLine!))
        _buildTraversalCard(
          element: currentLine!,
          coordinateSystem: coordinateSystem,
          mapScale: mapScale,
          isAttack: isAttack,
        ),
    ];

    if (cards.isEmpty) return const SizedBox.shrink();

    return Stack(
      clipBehavior: Clip.none,
      children: cards,
    );
  }
}

/// How wide a drawing's traversal-time card is, in the coordinates' units.
const traversalCardWidth = 8.0 * 7;

Widget _buildTraversalCard({
  required DrawingElement element,
  required CoordinateSystem coordinateSystem,
  required double mapScale,
  required bool isAttack,
}) {
  final anchor = _traversalAnchor(element);
  if (anchor == null) return const SizedBox.shrink();

  final unitsPerMeter = AgentData.inGameMeters * mapScale;
  if (unitsPerMeter <= 0) return const SizedBox.shrink();

  const cardHeightMeters = 3.5 * 7;
  const xOffsetMeters = 0.8;
  const yOffsetMeters = 0.8;

  final cardWidthScreen = coordinateSystem.scale(traversalCardWidth);
  final cardHeightScreen = coordinateSystem.scale(cardHeightMeters);
  final cardTopLeft = anchor.translate(
    xOffsetMeters * unitsPerMeter,
    -yOffsetMeters * unitsPerMeter,
  );
  final anchorScreen = coordinateSystem.coordinateToScreen(cardTopLeft);

  final timeSeconds = _calculateTraversalTime(
    element: element,
    unitsPerMeter: unitsPerMeter,
  );
  final label = "${timeSeconds.toStringAsFixed(2)}s";
  final labelStyle = TextStyle(
    fontSize: coordinateSystem.scale(10),
    color: Settings.tacticalVioletTheme.foreground,
    fontWeight: FontWeight.w600,
    decoration: TextDecoration.none,
  );
  final iconSize = coordinateSystem.scale(10).clamp(10.0, 20.0).toDouble();
  final leadingIcon = _buildTraversalModeIcon(
    profile: _traversalProfile(element),
    size: iconSize,
  );

  return Positioned(
    left: anchorScreen.dx,
    top: anchorScreen.dy,
    child: Container(
      width: cardWidthScreen,
      height: cardHeightScreen,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Settings.tacticalVioletTheme.card.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(coordinateSystem.scale(4)),
        border: Border.all(
          color: Settings.tacticalVioletTheme.border,
          width: 1,
        ),
      ),
      // Defensive-side drawings are rotated, so flip card text diagonally too.
      child: Transform(
        alignment: Alignment.center,
        transform: !isAttack
            ? Matrix4.diagonal3Values(-1.0, -1.0, 1.0)
            : Matrix4.identity(),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                leadingIcon,
                const SizedBox(width: 4),
                Text(
                  label,
                  style: labelStyle,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

Widget _buildTraversalModeIcon({
  required TraversalSpeedProfile profile,
  required double size,
}) {
  switch (profile) {
    case TraversalSpeedProfile.running:
      return Icon(
        LucideIcons.chevronsUp,
        size: size,
        color: Settings.tacticalVioletTheme.foreground,
      );
    case TraversalSpeedProfile.walking:
      return Icon(
        LucideIcons.chevronUp,
        size: size,
        color: Settings.tacticalVioletTheme.foreground,
      );
    case TraversalSpeedProfile.brimStim:
      return Image.asset(
        'assets/agents/Brimstone/1.webp',
        width: size,
        height: size,
      );
    case TraversalSpeedProfile.neonRun:
      return Image.asset(
        'assets/agents/Neon/3.webp',
        width: size,
        height: size,
      );
  }
}

double _calculateTraversalTime({
  required DrawingElement element,
  required double unitsPerMeter,
}) {
  double lengthUnits;
  if (element is FreeDrawing) {
    if (element.listOfPoints.length < 2) return 0.0;

    lengthUnits = element.cachedPolylineLengthUnits;
    if (!lengthUnits.isFinite || lengthUnits < 0) {
      lengthUnits = 0.0;
      for (int i = 0; i < element.listOfPoints.length - 1; i++) {
        lengthUnits +=
            (element.listOfPoints[i + 1] - element.listOfPoints[i]).distance;
      }
    }
  } else if (element is Line) {
    lengthUnits = (element.lineEnd - element.lineStart).distance;
  } else {
    return 0.0;
  }

  final distanceMeters = lengthUnits / unitsPerMeter;
  final speed = TraversalSpeed.metersPerSecond[_traversalProfile(element)] ??
      TraversalSpeed.metersPerSecond[TraversalSpeed.defaultProfile]!;
  if (speed <= 0) return 0.0;

  return distanceMeters / speed;
}

bool showsTraversalTime(DrawingElement element) {
  return switch (element) {
    FreeDrawing drawing => drawing.showTraversalTime,
    Line line => line.showTraversalTime,
    _ => false,
  };
}

TraversalSpeedProfile _traversalProfile(DrawingElement element) {
  return switch (element) {
    FreeDrawing drawing => drawing.traversalSpeedProfile,
    Line line => line.traversalSpeedProfile,
    _ => TraversalSpeed.defaultProfile,
  };
}

Offset? _traversalAnchor(DrawingElement element) {
  return switch (element) {
    FreeDrawing drawing when drawing.listOfPoints.isNotEmpty =>
      drawing.listOfPoints.last,
    Line line => line.lineEnd,
    _ => null,
  };
}

class DrawingPainter extends CustomPainter {
  static final _freeDashedPathCache =
      Expando<({double space, Path dashed})>('freeDashedPath');
  static final _lineDashedPathCache =
      Expando<({Offset start, Offset end, double space, Path dashed})>(
          'lineDashedPath');
  static final _rectDashedPathCache =
      Expando<({Rect rect, double space, Path dashed})>('rectDashedPath');

  final CoordinateSystem coordinateSystem;
  final List<DrawingElement> elements;
  final DrawingElement? currentLine;
  final int updateCounter;

  /// Drawings drawn [shift] from where they are saved, in this painter's
  /// coordinates, while a drag of the selection carries them.
  final Set<String> shiftedIds;
  final Offset shift;

  DrawingPainter({
    required this.updateCounter,
    required this.currentLine,
    required this.coordinateSystem,
    required this.elements,
    this.shiftedIds = const {},
    this.shift = Offset.zero,
  });

  static Path _buildDashedPath(Path source, double space) {
    if (space <= 0) return source;
    final partLength = space * 2;
    final dashed = Path();
    for (final pm in source.computeMetrics()) {
      final count = pm.length ~/ partLength;
      for (int i = 0; i < count; i++) {
        final start = partLength * i;
        dashed.addPath(pm.extractPath(start, start + space), Offset.zero);
      }
      final tail = pm.length % partLength;
      if (tail > 0) {
        dashed.addPath(
          pm.extractPath(pm.length - tail, pm.length),
          Offset.zero,
        );
      }
    }
    return dashed;
  }

  static Path _buildDashedLinePath(Offset start, Offset end, double space) {
    if (space <= 0) {
      return Path()
        ..moveTo(start.dx, start.dy)
        ..lineTo(end.dx, end.dy);
    }
    final dx = end.dx - start.dx;
    final dy = end.dy - start.dy;
    final length = math.sqrt(dx * dx + dy * dy);
    if (length <= 0) return Path();

    final ux = dx / length;
    final uy = dy / length;
    final partLength = space * 2;
    final count = length ~/ partLength;
    final dashed = Path();
    for (int i = 0; i < count; i++) {
      final segStart = partLength * i;
      final segEnd = segStart + space;
      dashed.moveTo(start.dx + ux * segStart, start.dy + uy * segStart);
      dashed.lineTo(start.dx + ux * segEnd, start.dy + uy * segEnd);
    }
    final tail = length % partLength;
    if (tail > 0) {
      final tailStart = length - tail;
      dashed.moveTo(start.dx + ux * tailStart, start.dy + uy * tailStart);
      dashed.lineTo(end.dx, end.dy);
    }
    return dashed;
  }

  static Path _cachedFreeDashedPath(Path source, double space) {
    final cached = _freeDashedPathCache[source];
    if (cached != null && cached.space == space) return cached.dashed;
    final dashed = _buildDashedPath(source, space);
    _freeDashedPathCache[source] = (space: space, dashed: dashed);
    return dashed;
  }

  static Path _cachedLineDashedPath(
    Line line,
    Offset start,
    Offset end,
    double space,
  ) {
    final cached = _lineDashedPathCache[line];
    if (cached != null &&
        cached.start == start &&
        cached.end == end &&
        cached.space == space) {
      return cached.dashed;
    }
    final dashed = _buildDashedLinePath(start, end, space);
    _lineDashedPathCache[line] = (
      start: start,
      end: end,
      space: space,
      dashed: dashed,
    );
    return dashed;
  }

  static Path _cachedRectDashedPath(
    DrawingElement element,
    Rect screenRect,
    double space, {
    required bool isOval,
  }) {
    final cached = _rectDashedPathCache[element];
    if (cached != null && cached.rect == screenRect && cached.space == space) {
      return cached.dashed;
    }
    final source = isOval
        ? (Path()..addOval(screenRect))
        : (Path()..addRect(screenRect));
    final dashed = _buildDashedPath(source, space);
    _rectDashedPathCache[element] = (
      rect: screenRect,
      space: space,
      dashed: dashed,
    );
    return dashed;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true
      ..strokeCap = StrokeCap.round;
    final double dashSpace = coordinateSystem.scale(10);

    void drawArrow(
      Canvas canvas,
      Paint paint,
      Offset from,
      Offset to,
      double thickness,
    ) {
      final (wing1, wing2) = arrowHeadWings(from, to, thickness);
      canvas.drawPath(
        Path()
          ..moveTo(to.dx, to.dy)
          ..lineTo(wing1.dx, wing1.dy)
          ..moveTo(to.dx, to.dy)
          ..lineTo(wing2.dx, wing2.dy),
        paint,
      );
    }

    void paintLine(Canvas canvas, Paint paint, Line line) {
      paint.strokeWidth = coordinateSystem.scale(line.thickness);
      final screenStartOffset =
          coordinateSystem.coordinateToScreen(line.lineStart);
      final screenEndOffset = coordinateSystem.coordinateToScreen(line.lineEnd);

      if (line.isDotted) {
        canvas.drawPath(
          _cachedLineDashedPath(
            line,
            screenStartOffset,
            screenEndOffset,
            dashSpace,
          ),
          paint,
        );
      } else {
        canvas.drawLine(screenStartOffset, screenEndOffset, paint);
      }

      if (line.hasArrow) {
        drawArrow(
          canvas,
          paint,
          screenStartOffset,
          screenEndOffset,
          line.thickness,
        );
      }
    }

    void paintEllipse(Canvas canvas, Paint paint, EllipseDrawing ellipse) {
      paint.strokeWidth = coordinateSystem.scale(ellipse.thickness);
      final screenRect = Rect.fromPoints(
        coordinateSystem.coordinateToScreen(ellipse.start),
        coordinateSystem.coordinateToScreen(ellipse.end),
      );

      if (ellipse.isDotted) {
        canvas.drawPath(
          _cachedRectDashedPath(ellipse, screenRect, dashSpace, isOval: true),
          paint,
        );
      } else {
        canvas.drawOval(screenRect, paint);
      }
    }

    void paintRectangle(Canvas canvas, Paint paint, RectangleDrawing rectangle) {
      paint.strokeWidth = coordinateSystem.scale(rectangle.thickness);
      final screenRect = Rect.fromPoints(
        coordinateSystem.coordinateToScreen(rectangle.start),
        coordinateSystem.coordinateToScreen(rectangle.end),
      );

      if (rectangle.isDotted) {
        canvas.drawPath(
          _cachedRectDashedPath(
            rectangle,
            screenRect,
            dashSpace,
            isOval: false,
          ),
          paint,
        );
      } else {
        canvas.drawRect(screenRect, paint);
      }
    }

    void paintElement(DrawingElement element) {
      paint.color = element.color;
      if (element is Line) {
        paintLine(canvas, paint, element);
      } else if (element is RectangleDrawing) {
        paintRectangle(canvas, paint, element);
      } else if (element is EllipseDrawing) {
        paintEllipse(canvas, paint, element);
      } else if (element is FreeDrawing) {
        final freeDrawing = element;
        paint.strokeWidth = coordinateSystem.scale(freeDrawing.thickness);
        List<Offset> points = freeDrawing.listOfPoints;
        if (points.length < 2) return;

        if (freeDrawing.isDotted) {
          canvas.drawPath(
            _cachedFreeDashedPath(freeDrawing.path, dashSpace),
            paint,
          );
        } else {
          canvas.drawPath(freeDrawing.path, paint);
        }

        if (freeDrawing.hasArrow) {
          if (points.length < 2) return;

          final from =
              coordinateSystem.coordinateToScreen(points[points.length - 2]);
          final to = coordinateSystem.coordinateToScreen(points.last);
          drawArrow(canvas, paint, from, to, freeDrawing.thickness);
        }
      }
    }

    for (final element in elements) {
      if (!shiftedIds.contains(element.id)) paintElement(element);
    }
    if (shiftedIds.isNotEmpty) {
      canvas.save();
      canvas.translate(shift.dx, shift.dy);
      for (final element in elements) {
        if (shiftedIds.contains(element.id)) paintElement(element);
      }
      canvas.restore();
    }

    if (currentLine != null) {
      paint.color = currentLine!.color;
      if (currentLine is FreeDrawing) {
        final drawingElement = currentLine as FreeDrawing;
        paint.strokeWidth = coordinateSystem.scale(drawingElement.thickness);

        if (drawingElement.isDotted) {
          canvas.drawPath(
            _buildDashedPath(drawingElement.path, dashSpace),
            paint,
          );
        } else {
          canvas.drawPath(drawingElement.path, paint);
        }

        final points = drawingElement.listOfPoints;
        if (drawingElement.hasArrow) {
          if (points.length < 2) return;
          final from =
              coordinateSystem.coordinateToScreen(points[points.length - 2]);
          final to = coordinateSystem.coordinateToScreen(points.last);
          drawArrow(canvas, paint, from, to, drawingElement.thickness);
        }
      } else if (currentLine is Line) {
        paintLine(canvas, paint, currentLine as Line);
      } else if (currentLine is RectangleDrawing) {
        paintRectangle(canvas, paint, currentLine as RectangleDrawing);
      } else if (currentLine is EllipseDrawing) {
        paintEllipse(canvas, paint, currentLine as EllipseDrawing);
      }
    }
  }

  @override
  bool shouldRepaint(DrawingPainter oldDelegate) {
    if (oldDelegate.updateCounter != updateCounter ||
        oldDelegate.shift != shift ||
        !identical(oldDelegate.shiftedIds, shiftedIds) ||
        oldDelegate.coordinateSystem.isScreenshot) {
      return true;
    }
    return false;
  }
}
