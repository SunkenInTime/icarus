import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/text_provider.dart';
import 'package:icarus/providers/utility_provider.dart';

PlacedWidget? placedItemById(ProviderContainer container, String id) {
  for (final items in <List<PlacedWidget>>[
    container.read(agentProvider),
    container.read(abilityProvider),
    container.read(textProvider),
    container.read(placedImageProvider).images,
    container.read(utilityProvider),
  ]) {
    for (final item in items) {
      if (item.id == id) return item;
    }
  }
  return null;
}

const captionMaxLength = 2000;

void setCaption(ProviderContainer container, String id, String caption) {
  switch (placedItemById(container, id)) {
    case PlacedAgentNode():
      container.read(agentProvider.notifier).setCaption(id, caption);
    case PlacedAbility():
      container.read(abilityProvider.notifier).setCaption(id, caption);
    case PlacedText():
      container.read(textProvider.notifier).setCaption(id, caption);
    case PlacedImage():
      container.read(placedImageProvider.notifier).setCaption(id, caption);
    case PlacedUtility():
      container.read(utilityProvider.notifier).setCaption(id, caption);
    default:
      return;
  }
  container.read(strategyProvider.notifier).setUnsaved();
}

typedef CaptionPlace = ({String? strategyId, String? pageId});

CaptionPlace currentCaptionPlace(ProviderContainer container) => (
      strategyId: container.read(strategyProvider).strategyId,
      pageId: container.read(strategyPageSessionProvider).activePageId,
    );

bool finishCaption(
  ProviderContainer container,
  String id,
  CaptionPlace place,
  String caption,
) {
  if (container.read(strategyStoppedHereProvider) ||
      currentCaptionPlace(container) != place ||
      placedItemById(container, id) == null) {
    return false;
  }
  setCaption(container, id, caption);
  return true;
}
