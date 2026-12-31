import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/widgets/folder_card.dart';
import 'package:icarus/widgets/hover_dot_grid.dart';
import 'package:icarus/widgets/strategy_tile/strategy_tile.dart';

/// Pulsing placeholders where a tab's cards will stand, shown while the tab
/// has nothing to show yet.
class LibraryLoadingSkeleton extends StatefulWidget {
  const LibraryLoadingSkeleton({super.key, this.folders = true});

  /// Whether the tab can hold folders, which stand in a row of their own.
  final bool folders;

  @override
  State<LibraryLoadingSkeleton> createState() => _LibraryLoadingSkeletonState();
}

class _LibraryLoadingSkeletonState extends State<LibraryLoadingSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
      _controller.value = 1;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _placeholder(double radius) => Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: strategyTileGutterOutset,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Settings.tacticalVioletTheme.muted.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(radius),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const Positioned.fill(
          child: Padding(
            padding: EdgeInsets.all(4),
            child: HoverDotGrid(),
          ),
        ),
        Positioned.fill(
          child: FadeTransition(
            opacity: Tween<double>(begin: 0.45, end: 0.9).animate(
              CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                const minTileWidth = 250;
                const padding = 32;
                final columns = math.max(
                  1,
                  ((constraints.maxWidth - padding + strategyTileGridSpacing) /
                          (minTileWidth + strategyTileGridSpacing))
                      .floor(),
                );
                return CustomScrollView(
                  physics: const NeverScrollableScrollPhysics(),
                  slivers: [
                    if (widget.folders)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(
                          16 - folderCardGutterOutset,
                          16,
                          16 - folderCardGutterOutset,
                          8,
                        ),
                        sliver: SliverGrid.count(
                          crossAxisCount: columns,
                          childAspectRatio: (constraints.maxWidth -
                                  2 * (16 - folderCardGutterOutset)) /
                              columns /
                              folderCardHeight,
                          children: [
                            for (var i = 0; i < math.min(columns, 3); i++)
                              _placeholder(10),
                          ],
                        ),
                      ),
                    SliverPadding(
                      padding: const EdgeInsets.all(
                        16 - strategyTileGutterOutset,
                      ),
                      sliver: SliverGrid.builder(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          mainAxisExtent: strategyTileGridMainAxisExtent,
                        ),
                        itemCount: columns * 2,
                        itemBuilder: (_, __) => Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: strategyTileGutterOutset,
                          ),
                          child: _placeholder(strategyTileOuterRadius),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
