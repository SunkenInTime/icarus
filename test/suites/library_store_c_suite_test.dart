import 'suite_isolation.dart';

import '../library_store/call_governor_cases.dart' as c_0;
import '../library_store/cloud_open_cost_cases.dart' as c_1;
import '../library_store/cloud_sender_access_cases.dart' as c_2;
import '../library_store/cloud_sender_landed_gone_cases.dart' as c_3;
import '../library_store/cloud_sender_shown_pages_cases.dart' as c_4;
import '../library_store/library_export_corpus_cases.dart' as c_5;
import '../library_store/library_migration_cases.dart' as c_6;
import '../library_store/library_record_untouched_by_edits_cases.dart' as c_7;
import '../library_store/live_held_rows_cases.dart' as c_8;
import '../library_store/live_take_behind_send_cases.dart' as c_9;
import '../library_store/load_keeps_stored_items_cases.dart' as c_10;
import '../library_store/read_governor_cases.dart' as c_11;
import '../library_store/sender_before_any_open_cases.dart' as c_12;
import '../library_store/store_canvas_commit_cases.dart' as c_13;
import '../library_store/store_keep_offer_cases.dart' as c_14;
import '../library_store/store_library_cases.dart' as c_15;
import '../library_store/store_picture_uploaded_cases.dart' as c_16;
import '../library_store/store_pictures_held_cases.dart' as c_17;
import '../library_store/store_problem_log_cases.dart' as c_18;
import '../library_store/store_page_save_cases.dart' as c_19;
import '../library_store/store_read_on_open_cases.dart' as c_20;
import '../library_store/store_trashed_page_cases.dart' as c_21;

void main() {
  suiteGroup('call_governor', c_0.main);
  suiteGroup('cloud_open_cost', c_1.main);
  suiteGroup('cloud_sender_access', c_2.main);
  suiteGroup('cloud_sender_landed_gone', c_3.main);
  suiteGroup('cloud_sender_shown_pages', c_4.main);
  suiteGroup('library_export_corpus', c_5.main);
  suiteGroup('library_migration', c_6.main);
  suiteGroup('library_record_untouched_by_edits', c_7.main);
  suiteGroup('live_held_rows', c_8.main);
  suiteGroup('live_take_behind_send', c_9.main);
  suiteGroup('load_keeps_stored_items', c_10.main);
  suiteGroup('read_governor', c_11.main);
  suiteGroup('sender_before_any_open', c_12.main);
  suiteGroup('store_canvas_commit', c_13.main);
  suiteGroup('store_keep_offer', c_14.main);
  suiteGroup('store_library', c_15.main);
  suiteGroup('store_picture_uploaded', c_16.main);
  suiteGroup('store_pictures_held', c_17.main);
  suiteGroup('store_problem_log', c_18.main);
  suiteGroup('store_page_save', c_19.main);
  suiteGroup('store_read_on_open', c_20.main);
  suiteGroup('store_trashed_page', c_21.main);
}
