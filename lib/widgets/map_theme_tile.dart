import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/widgets/asset_svg.dart';
import 'package:icarus/widgets/map_svg_color_mapper.dart';
import 'package:icarus/widgets/press_scale.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

const double _captionHeight = 36;

/// Lays map theme tiles out in as many equal columns as fit, never fewer
/// than two.
class MapThemeTileGrid extends StatelessWidget {
  const MapThemeTileGrid({super.key, required this.children});

  final List<Widget> children;

  static const double _minTileWidth = 220;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final gap = width < 2 * _minTileWidth ? 12.0 : 16.0;
        final columns =
            math.max(2, (width + gap) ~/ (_minTileWidth + gap)).toInt();
        final tileWidth =
            ((width - gap * (columns - 1)) / columns).floorToDouble();
        return Wrap(
          spacing: gap,
          runSpacing: 8,
          children: [
            for (final child in children)
              SizedBox(
                key: child.key,
                width: tileWidth,
                height: tileWidth * 0.6 + _captionHeight,
                child: child,
              ),
          ],
        );
      },
    );
  }
}

/// A map theme shown as the current map drawn in its colors.
class MapThemeTile extends StatefulWidget {
  const MapThemeTile({
    super.key,
    required this.name,
    required this.palette,
    required this.isSelected,
    required this.onTap,
    this.menu,
  });

  final String name;
  final MapThemePalette palette;
  final bool isSelected;
  final VoidCallback? onTap;
  final Widget? menu;

  @override
  State<MapThemeTile> createState() => _MapThemeTileState();
}

class _MapThemeTileState extends State<MapThemeTile> {
  final _focus = FocusNode();
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  void _onFocus() => setState(() {});

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;
    final canTap = widget.onTap != null;
    // Not hasFocus, which its menu button being focused also sets.
    final focused = _focus.hasPrimaryFocus;
    return Semantics(
      button: true,
      selected: widget.isSelected,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          focusNode: _focus,
          onTap: widget.onTap,
          onHover: (hovered) => setState(() => _hovered = hovered),
          mouseCursor:
              canTap ? SystemMouseCursors.click : SystemMouseCursors.basic,
          borderRadius: BorderRadius.circular(12),
          hoverColor: Colors.transparent,
          focusColor: Colors.transparent,
          highlightColor: Colors.transparent,
          splashFactory: NoSplash.splashFactory,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: PressScale(
                  enabled: canTap,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    curve: Settings.easeOut,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      gradient: RadialGradient(
                        radius: 1.5,
                        colors: [theme.card, theme.background],
                      ),
                    ),
                    foregroundDecoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        width: widget.isSelected || focused ? 2 : 1,
                        color: focused
                            ? theme.foreground
                            : widget.isSelected
                                ? Settings.accentInk
                                : _hovered && canTap
                                    ? theme.mutedForeground
                                        .withValues(alpha: 0.5)
                                    : theme.border,
                      ),
                    ),
                    child: _MapCrop(palette: widget.palette),
                  ),
                ),
              ),
              SizedBox(
                height: _captionHeight,
                child: Row(
                  children: [
                    const SizedBox(width: 2),
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              widget.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w400),
                            ),
                          ),
                          if (widget.isSelected) ...[
                            const SizedBox(width: 6),
                            const Icon(
                              LucideIcons.check,
                              size: 16,
                              color: Settings.accentInk,
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (widget.menu case final menu?) menu,
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The top of the current map, large enough to read its walls and sites. Drawn
/// from attack, so every tile keeps the same crop whichever side is showing.
class _MapCrop extends ConsumerWidget {
  const _MapCrop({required this.palette});

  final MapThemePalette palette;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final map = ref.watch(mapProvider.select((state) => state.currentMap));
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight * 1.6;
        return OverflowBox(
          alignment: Alignment.topCenter,
          maxHeight: height,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: ExcludeSemantics(
              child: RepaintBoundary(
                child: AssetSvg(
                  'assets/maps/${Maps.mapNames[map]}_map.svg',
                  height: height - 12,
                  colorMapper: MapSvgColorMapper.forPalette(palette),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The last tile: makes a new profile. [note] says why it can't.
class NewMapThemeTile extends StatelessWidget {
  const NewMapThemeTile({
    super.key,
    required this.label,
    required this.onTap,
    this.note,
  });

  final String label;
  final VoidCallback? onTap;
  final String? note;

  @override
  Widget build(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;
    final muted = ShadTheme.of(context).textTheme.small.copyWith(
          color: theme.mutedForeground,
          fontWeight: FontWeight.w400,
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: _captionHeight),
      child: Opacity(
        opacity: onTap == null ? 0.5 : 1,
        child: PressScale(
          enabled: onTap != null,
          child: Material(
            color: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: theme.input),
            ),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(12),
              hoverColor: theme.secondary.withValues(alpha: 0.45),
              splashFactory: NoSplash.splashFactory,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(LucideIcons.plus,
                      size: 18, color: theme.mutedForeground),
                  const SizedBox(height: 6),
                  Text(label, style: muted, textAlign: TextAlign.center),
                  if (note case final note?)
                    Text(note, style: muted.copyWith(fontSize: 12)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
