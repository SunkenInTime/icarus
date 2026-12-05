import 'suite_isolation.dart';

import '../action_history_hydration_cases.dart' as c_0;
import '../action_provider_bulk_clear_cases.dart' as c_1;
import '../auto_save_button_cases.dart' as c_2;
import '../auto_strategy_name_cases.dart' as c_3;
import '../autosave_timer_ends_with_provider_cases.dart' as c_4;
import '../delete_menu_focus_cases.dart' as c_5;
import '../edits_without_undo_cases.dart' as c_6;
import '../folder_content_empty_states_cases.dart' as c_7;
import '../folder_content_visibility_cases.dart' as c_8;
import '../folder_grid_alignment_cases.dart' as c_9;
import '../folder_icon_registry_cases.dart' as c_10;
import '../library_actions_cases.dart' as c_11;
import '../library_entries_cases.dart' as c_12;
import '../library_export_cloud_cases.dart' as c_13;
import '../library_export_contents_cases.dart' as c_14;
import '../library_navigation_provider_cases.dart' as c_15;
import '../library_under_editor_coordinates_cases.dart' as c_16;
import '../library_workspace_provider_cases.dart' as c_17;
import '../new_strategy_open_cases.dart' as c_18;
import '../open_as_asked_cases.dart' as c_19;
import '../open_attempt_cases.dart' as c_20;
import '../open_replays_cases.dart' as c_21;

void main() {
  suiteGroup('action_history_hydration', c_0.main);
  suiteGroup('action_provider_bulk_clear', c_1.main);
  suiteGroup('auto_save_button', c_2.main);
  suiteGroup('auto_strategy_name', c_3.main);
  suiteGroup('autosave_timer_ends_with_provider', c_4.main);
  suiteGroup('delete_menu_focus', c_5.main);
  suiteGroup('edits_without_undo', c_6.main);
  suiteGroup('folder_content_empty_states', c_7.main);
  suiteGroup('folder_content_visibility', c_8.main);
  suiteGroup('folder_grid_alignment', c_9.main);
  suiteGroup('folder_icon_registry', c_10.main);
  suiteGroup('library_actions', c_11.main);
  suiteGroup('library_entries', c_12.main);
  suiteGroup('library_export_cloud', c_13.main);
  suiteGroup('library_export_contents', c_14.main);
  suiteGroup('library_navigation_provider', c_15.main);
  suiteGroup('library_under_editor_coordinates', c_16.main);
  suiteGroup('library_workspace_provider', c_17.main);
  suiteGroup('new_strategy_open', c_18.main);
  suiteGroup('open_as_asked', c_19.main);
  suiteGroup('open_attempt', c_20.main);
  suiteGroup('open_replays', c_21.main);
}
