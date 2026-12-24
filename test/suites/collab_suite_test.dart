import 'suite_isolation.dart';

import '../collab/cloud_library_copy_cases.dart' as c_0;
import '../collab/cloud_strategy_copy_box_cases.dart' as c_1;
import '../collab/cloud_sync_error_message_cases.dart' as c_2;
import '../collab/convex_client_auth_cases.dart' as c_3;
import '../collab/convex_read_protocol_cases.dart' as c_4;
import '../collab/field_merge_cases.dart' as c_5;
import '../collab/live_watch_model_cases.dart' as c_6;
import '../collab/native_connection_generation_cases.dart' as c_7;
import '../collab/page_list_shell_cases.dart' as c_8;
import '../collab/page_slices_cases.dart' as c_9;
import '../collab/presence_room_cases.dart' as c_10;
import '../collab/referenced_asset_ids_cases.dart' as c_11;
import '../collab/released_batch_arguments_cases.dart' as c_12;
import '../collab/stamped_transport_cases.dart' as c_13;
import '../collab/store_batch_cases.dart' as c_14;
import '../collab/store_reads_cases.dart' as c_15;
import '../collab/strategy_presence_provider_cases.dart' as c_16;
import '../collab/unchanged_slices_cases.dart' as c_17;

void main() {
  suiteGroup('cloud_library_copy', c_0.main);
  suiteGroup('cloud_strategy_copy_box', c_1.main);
  suiteGroup('cloud_sync_error_message', c_2.main);
  suiteGroup('convex_client_auth', c_3.main);
  suiteGroup('convex_read_protocol', c_4.main);
  suiteGroup('field_merge', c_5.main);
  suiteGroup('live_watch_model', c_6.main);
  suiteGroup('native_connection_generation', c_7.main);
  suiteGroup('page_list_shell', c_8.main);
  suiteGroup('page_slices', c_9.main);
  suiteGroup('presence_room', c_10.main);
  suiteGroup('referenced_asset_ids', c_11.main);
  suiteGroup('released_batch_arguments', c_12.main);
  suiteGroup('stamped_transport', c_13.main);
  suiteGroup('store_batch', c_14.main);
  suiteGroup('store_reads', c_15.main);
  suiteGroup('strategy_presence_provider', c_16.main);
  suiteGroup('unchanged_slices', c_17.main);
}
