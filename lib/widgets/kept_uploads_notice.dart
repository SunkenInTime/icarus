import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/library_store/store_pictures.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus_library/icarus_library.dart' show LibraryStore;

Future<void> tellUploadsKept(
  ProviderContainer container,
  AppLocalizations l10n,
  LibraryStore? store, {
  required String strategyId,
  required String accountId,
}) async {
  final kept = {
    for (final job in container.read(cloudMediaUploadQueueProvider).jobs)
      if (job.accountId == accountId && job.strategyPublicId == strategyId)
        job.assetPublicId,
  };
  if (kept.isEmpty) return;
  final inUse = store != null &&
      (await picturesHeld(store, strategyId, kept)).held.containsAll(kept);
  Settings.showToast(
    message: inUse
        ? l10n.strategyAccessDiscardImagesInUse(kept.length)
        : l10n.strategyAccessDiscardImagesKept(kept.length),
    backgroundColor: Settings.tacticalVioletTheme.primary,
  );
}
