import 'suite_isolation.dart';

import '../providers/auth_provider_cases.dart' as c_0;
import '../providers/cloud_library_action_providers_cases.dart' as c_1;
import '../providers/editing_presence_provider_cases.dart' as c_2;
import '../providers/folder_delete_cases.dart' as c_3;
import '../providers/folder_provider_cases.dart' as c_4;
import '../providers/remote_library_provider_cases.dart' as c_5;
import '../providers/replay_capture_queue_cases.dart' as c_6;
import '../providers/strategy_copy_refresher_cases.dart' as c_7;
import '../providers/strategy_delete_on_shut_store_cases.dart' as c_8;
import '../providers/strategy_duplicate_cases.dart' as c_9;
import '../providers/strategy_rename_cases.dart' as c_10;

void main() {
  suiteGroup('auth_provider', c_0.main);
  suiteGroup('cloud_library_action_providers', c_1.main);
  suiteGroup('editing_presence_provider', c_2.main);
  suiteGroup('folder_delete', c_3.main);
  suiteGroup('folder_provider', c_4.main);
  suiteGroup('remote_library_provider', c_5.main);
  suiteGroup('replay_capture_queue', c_6.main);
  suiteGroup('strategy_copy_refresher', c_7.main);
  suiteGroup('strategy_delete_on_shut_store', c_8.main);
  suiteGroup('strategy_duplicate', c_9.main);
  suiteGroup('strategy_rename', c_10.main);
}
