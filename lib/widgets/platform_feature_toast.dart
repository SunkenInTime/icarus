import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/image_provider.dart';

/// Returns true when [feature] runs here. Otherwise tells the user, in one
/// short toast, that it is desktop-only, coming to the web beta or needs an
/// account, and returns false so the caller can stop.
bool ensureFeatureAvailable(WidgetRef ref, PlatformFeature feature) {
  final l10n = ref.read(l10nProvider);
  final message =
      ref.read(platformPolicyProvider).unavailableMessage(l10n, feature) ??
          (feature == PlatformFeature.addImages &&
                  !ref.read(openStrategyKeepsImagesProvider)
              ? l10n.serviceMsgImagesNeedAccount
              : null);
  if (message == null) return true;
  // Not an error: the neutral surface, not the destructive one.
  Settings.showToast(
    message: message,
    backgroundColor: Settings.tacticalVioletTheme.secondary,
  );
  return false;
}
