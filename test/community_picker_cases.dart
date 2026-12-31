import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/community_provider.dart';
import 'package:icarus/widgets/community/community_search_bar.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'editor_on_screen_support.dart' show loadAppFonts;

class _SignedOut extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState.fromSession(null);
}

void main() {
  testWidgets('the picker is built before it opens, and once', (tester) async {
    await tester.runAsync(loadAppFonts);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authProvider.overrideWith(_SignedOut.new)],
        child: ShadApp(
          theme: ShadThemeData(
            colorScheme: Settings.tacticalVioletTheme,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: CommunitySearchBar(
                onPanelChanged: (_) {},
                maxPanelHeight: 560,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(CommunitySearchBar)),
    );
    final bar = find.byType(CommunitySearchBar);
    final breeze = find.text('Breeze');
    final closed = tester.getSize(bar);
    expect(breeze, findsNothing);
    Widget tile() => tester.widget(find.text('Breeze', skipOffstage: false));

    for (var round = 0; round < 2; round++) {
      final ready = tile();
      await tester.tap(find.byKey(const ValueKey('community-search-field')));
      await tester.pumpAndSettle();
      expect(breeze, findsOneWidget);
      expect(tile(), same(ready), reason: 'opening builds no tile');

      await tester.tap(breeze);
      await tester.pumpAndSettle();
      expect(
        container.read(communityFilterProvider).map,
        round == 0 ? MapValue.breeze : isNull,
      );

      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(breeze, findsNothing);
      expect(tester.getSize(bar), closed);
    }
  });
}
