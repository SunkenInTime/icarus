import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart'
    show storeFactOf;
import 'package:icarus/strategy/local_draft.dart';
import 'package:icarus/strategy/store_page_structure.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/strategy/strategy_page_source.dart'
    show storeOwnedProvider;
import 'package:icarus_library/icarus_library.dart'
    show Found, LibraryStore, ReadablePageSettings;

typedef MarkerSizes = ({double agentSize, double abilitySize});

MarkerSizes sizesOf(StrategySettings settings) =>
    (agentSize: settings.agentSize, abilitySize: settings.abilitySize);

bool markerSizesDifferAcrossPages(Iterable<MarkerSizes> pages) {
  MarkerSizes? first;
  for (final page in pages) {
    final reference = first ??= page;
    if ((page.agentSize - reference.agentSize).abs() > 1e-6) return true;
    if ((page.abilitySize - reference.abilitySize).abs() > 1e-6) return true;
  }
  return false;
}

Iterable<MarkerSizes> localPageSizes({
  required StrategyData? strategy,
  required String? activePageId,
  required StrategySettings liveSettings,
}) {
  final pages = strategy?.pages ?? const [];
  final effectiveActiveId =
      activePageId ?? (pages.isEmpty ? null : pages.first.id);
  return [
    for (final page in pages)
      sizesOf(page.id == effectiveActiveId ? liveSettings : page.settings),
  ];
}

Future<Map<String, MarkerSizes>> storedPageSizes(
  LibraryStore store,
  String strategyId, {
  bool draft = false,
}) async =>
    switch (await store.readStrategy(strategyId, draft: draft)) {
      Found(:final value) => {
          for (final page in StorePageStructure.livePagesOf(value))
            if (value.settings[page.publicId]
                case ReadablePageSettings(:final settings))
              page.publicId: (
                agentSize: settings?.agentSize ?? Settings.agentSize,
                abilitySize: settings?.abilitySize ?? Settings.abilitySize,
              ),
        },
      _ => const {},
    };

final storePageSizesProvider = StreamProvider<Map<String, MarkerSizes>>((ref) {
  final owned = ref.watch(storeOwnedProvider);
  if (owned == null) return Stream.value(const {});
  return storeFactOf(
    ref,
    owned,
    () => storedPageSizes(
      owned.store,
      owned.strategyId,
      draft: owned.onDraft,
    ),
    same: mapEquals,
  ).values;
});
