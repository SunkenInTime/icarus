import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus/strategy/local_library.dart';

Future<void> deleteImagesNothingUses(
  StrategyData strategy,
  Future<void> Function(String strategyId, List<String> used) deleteUnused, {
  LocalLibrary library = const LocalLibrary(),
}) async {
  final aside = await library.picturesKeptAside(strategy.id);
  if (aside == null) return;
  await deleteUnused(strategy.id, [
    for (final page in strategy.pages) ...[
      for (final image in page.imageData) image.pictureId,
      for (final link in page.lineUpLinks)
        for (final image in link.images) image.id,
    ],
    ...aside,
  ]);
}
