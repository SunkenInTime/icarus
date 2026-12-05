import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/painting.dart' show Offset;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/canonical_json.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/collab/cloud_results.dart';
import 'package:icarus/collab/collab_models.dart' show RemotePageSnapshot;
import 'package:icarus/collab/convex_client.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/page_copy_id.dart';
import 'package:icarus/const/sort_index_order.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/library_rows/page_items.dart';
import 'package:icarus/library_store/call_governor.dart' show WordFrom;
import 'package:icarus/library_store/cloud_sender.dart';
import 'package:icarus/library_store/cloud_sender_provider.dart';
import 'package:icarus/library_store/held_reads.dart'
    show RefusedResults, SenderStepThrows;
import 'package:icarus/library_store/landed_retiring.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/library_store_sqlite.dart';
import 'package:icarus/library_store/server_rows.dart';
import 'package:icarus/library_store/stall_exits.dart';
import 'package:icarus/library_store/sender_store.dart';
import 'package:icarus/library_store/slowed_engine.dart';
import 'package:icarus/library_store/storage_failure_words.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/providers/collab/active_page_live_sync_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart';
import 'package:icarus/providers/collab/drawn_cloud_pages_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/editor_subscriptions_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/in_app_debug_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/strategy_image_source.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/text_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/strategy/store_sync_face.dart';
import 'package:icarus/strategy/strategy_import_export.dart'
    show cloudStrategyExporterProvider;
import 'package:icarus/strategy/strategy_page_source.dart'
    show storeOwnedProvider;
import 'package:icarus_library/icarus_library.dart' hide ElementDeleteOp;
import 'package:icarus_library/icarus_library.dart' as queue
    show ElementDeleteOp;
import 'package:uuid/uuid.dart';


part 'cloud_store/canvas_checks.dart';
part 'cloud_store/cloud_store_log.dart';
part 'cloud_store/media_and_positions.dart';
part 'cloud_store/sender_checks.dart';
part 'cloud_store/server_comparison.dart';
part 'cloud_store/store_mutations.dart';

CloudSender? _sending(ProviderContainer c) =>
    c.exists(cloudSenderProvider) ? c.read(cloudSenderProvider) : null;

CloudSender _sender(ProviderContainer c) =>
    _sending(c) ??
    (throw StateError('the cloud store does not send in this run'));

LibraryStore _storeOf(ProviderContainer c) => _sender(c).store.store;

String _senderWords(ProviderContainer c) => _viewWords(_sender(c).view);

String _viewWords(SenderView view) => [
      view.run,
      for (final MapEntry(:key, :value) in view.strategies.entries)
        '$key: $value',
    ].join('; ');

bool _nothingToSend(
  ProviderContainer c,
  CloudSender sender,
  SenderView view,
) =>
    switch (c.read(libraryStoreProvider)) {
      LibraryStoreReady(:final store) => !identical(store, sender.store.store),
      _ => true,
    } &&
    (c.read(authProvider).user?.id ?? '').isEmpty &&
    view.strategies.isEmpty;

const _nothingToSendWords = ' (the store it served is no longer open, nobody '
    'was signed in and it had served no strategy)';

Account _signedIn(ProviderContainer c) =>
    switch (c.read(authProvider).user?.id) {
      final String id when id.isNotEmpty => Account(id),
      _ => throw StateError('nobody is signed in'),
    };
