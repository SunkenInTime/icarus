import 'package:hive_ce_flutter/adapters.dart';
import 'package:icarus/collab/durable_cloud_media_outbox.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/services/auth_callback_uri.dart';
import 'package:icarus/share/share_link_format.dart';
import 'package:icarus_library/icarus_library.dart';

Uri? webAppRedirect(Uri page, {String? pendingShareCode}) {
  if (page.origin != icarusBetaOrigin.origin ||
      ((page.path.isEmpty || page.path == '/') && pendingShareCode != null) ||
      classifyAuthCallbackUri(page, redirectUri: webAuthRedirectUri(page)) !=
          AuthCallback.none) {
    return null;
  }
  return page.replace(host: icarusWebOrigin.host);
}

Future<bool> betaWorkIsSynced(LibraryStore store) async {
  if (Hive.box<dynamic>(HiveBoxNames.strategyOutboxBox)
          .keys
          .any((key) => key != durableOutboxVersionKey) ||
      Hive.box<dynamic>(HiveBoxNames.cloudMediaOutboxBox)
          .keys
          .any((key) => key != durableCloudMediaOutboxVersionKey)) {
    return false;
  }

  final library = store.library;
  if (library is! LibraryOpen ||
      library.list.unreadableStrategies.isNotEmpty ||
      library.list.unplaced.isNotEmpty) {
    return false;
  }
  for (final summary in library.list.strategies) {
    final read = await store.readStrategy(summary.publicId);
    if (read is! Found<StrategyContent>) return false;
    final sync = read.value.sync;
    if (sync is! CloudStrategy || sync.tally.unsentWork != 0) return false;
  }
  return true;
}
