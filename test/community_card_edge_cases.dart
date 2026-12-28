import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/community_models.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/widgets/community/community_map_art.dart';
import 'package:icarus/widgets/community/community_post_card.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

void main() {
  for (final scale in [1.0, 1.25, 1.5, 2.0]) {
    testWidgets('no picture shows around the foot of a card at ${scale}x',
        (tester) async {
      tester.view.devicePixelRatio = scale;
      tester.view.physicalSize = const Size(400, 400) * scale;
      addTearDown(tester.view.reset);
      final boundary = GlobalKey();
      await tester.pumpWidget(
        ShadApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: boundary,
              child: SizedBox(
                // A width that puts the picture's right side between pixels.
                width: 309.3,
                height: 270,
                child: CommunityPostCard(
                  post: CommunityPost(
                    publicId: 'post-1',
                    title: '',
                    map: MapValue.summit,
                    side: CommunitySide.mixed,
                    agents: const [],
                    authorName: null,
                    authorAvatarUrl: null,
                    starCount: 0,
                    pageCount: 1,
                    lineupCount: 0,
                    publishedAt: DateTime(2026, 11, 1),
                    strategyPublicId: 'snapshot-1',
                    shareToken: 'token',
                  ),
                  starred: false,
                  starCount: 0,
                  onOpen: () {},
                  onStar: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => precacheImage(
          tester.widget<Image>(find.byType(Image).first).image,
          tester.element(find.byType(CommunityPostCard)),
        ),
      );
      await tester.pumpAndSettle();

      final picture = tester.getRect(find.byType(CommunityMapArt));
      final pixels = await tester.runAsync(() async {
        final image = await (boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary)
            .toImage(pixelRatio: scale);
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        return (width: image.width, bytes: data!);
      });
      Color at(int x, int y) {
        final i = (y * pixels!.width + x) * 4;
        int channel(int n) => pixels.bytes.getUint8(i + n);
        return Color.fromARGB(255, channel(0), channel(1), channel(2));
      }

      final card = Settings.tacticalVioletTheme.card;
      expect(
        at((picture.center.dx * scale).round(),
            ((picture.top + 20) * scale).round()),
        isNot(card),
        reason: 'the picture is drawn',
      );
      final strays = [
        for (var y = ((picture.top + picture.height * 0.9) * scale).ceil();
            y < ((picture.bottom + 1) * scale).floor();
            y++)
          for (var x = ((picture.left - 1) * scale).ceil();
              x < ((picture.right + 1) * scale).floor();
              x++)
            if (at(x, y) != card) '($x, $y) ${at(x, y)}',
      ];
      expect(strays, isEmpty);
    });
  }
}
