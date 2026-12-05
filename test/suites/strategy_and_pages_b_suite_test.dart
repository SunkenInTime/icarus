import 'suite_isolation.dart';

import '../open_window_cases.dart' as c_22;
import '../page_copy_id_cases.dart' as c_23;
import '../page_occluders_cases.dart' as c_24;
import '../page_screenshot_cases.dart' as c_25;
import '../page_screenshots_cases.dart' as c_26;
import '../page_switch_edit_window_cases.dart' as c_27;
import '../page_switch_mesh_cases.dart' as c_28;
import '../page_transition_overlay_cases.dart' as c_29;
import '../store_page_commit_cases.dart' as c_30;
import '../store_save_facts_cases.dart' as c_31;
import '../store_sync_face_cases.dart' as c_32;
import '../store_undo_guard_cases.dart' as c_33;
import '../strategy_edit_access_cases.dart' as c_34;
import '../strategy_image_source_cases.dart' as c_35;
import '../strategy_page_semantics_cases.dart' as c_36;
import '../strategy_page_session_provider_cases.dart' as c_37;
import '../strategy_provider_save_queue_cases.dart' as c_38;
import '../strategy_settings_provider_cases.dart' as c_39;
import '../strategy_switch_side_cases.dart' as c_40;
import '../strategy_tile_details_cases.dart' as c_41;
import '../strategy_view_skeleton_cases.dart' as c_42;
import '../unsaved_strategy_guard_cases.dart' as c_43;

void main() {
  suiteGroup('open_window', c_22.main);
  suiteGroup('page_copy_id', c_23.main);
  suiteGroup('page_occluders', c_24.main);
  suiteGroup('page_screenshot', c_25.main);
  suiteGroup('page_screenshots', c_26.main);
  suiteGroup('page_switch_edit_window', c_27.main);
  suiteGroup('page_switch_mesh', c_28.main);
  suiteGroup('page_transition_overlay', c_29.main);
  suiteGroup('store_page_commit', c_30.main);
  suiteGroup('store_save_facts', c_31.main);
  suiteGroup('store_sync_face', c_32.main);
  suiteGroup('store_undo_guard', c_33.main);
  suiteGroup('strategy_edit_access', c_34.main);
  suiteGroup('strategy_image_source', c_35.main);
  suiteGroup('strategy_page_semantics', c_36.main);
  suiteGroup('strategy_page_session_provider', c_37.main);
  suiteGroup('strategy_provider_save_queue', c_38.main);
  suiteGroup('strategy_settings_provider', c_39.main);
  suiteGroup('strategy_switch_side', c_40.main);
  suiteGroup('strategy_tile_details', c_41.main);
  suiteGroup('strategy_view_skeleton', c_42.main);
  suiteGroup('unsaved_strategy_guard', c_43.main);
}
