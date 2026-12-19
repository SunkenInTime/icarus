import 'suite_isolation.dart';

import '../library_store/cloud_sender_access_lost_reads_cases.dart' as c_0;
import '../library_store/cloud_sender_admission_cases.dart' as c_1;
import '../library_store/cloud_sender_calls_out_rules_cases.dart' as c_2;
import '../library_store/cloud_sender_cases.dart' as c_3;
import '../library_store/cloud_sender_model_cases.dart' as c_4;
import '../library_store/cloud_sender_reorder_cost_cases.dart' as c_5;
import '../library_store/drive_lost_answer_cases.dart' as c_6;
import '../library_store/drive_runs_cases.dart' as c_7;
import '../library_store/drive_server_comparison_cases.dart' as c_8;
import '../library_store/drive_session_openings_cases.dart' as c_9;
import '../library_store/library_migration_corpus_cases.dart' as c_10;
import '../library_store/library_migration_start_cases.dart' as c_11;
import '../library_store/page_take_budget_cases.dart' as c_12;
import '../library_store/store_choices_cases.dart' as c_13;
import '../library_store/store_comparison_cases.dart' as c_14;
import '../library_store/store_viewer_words_cases.dart' as c_15;
import '../library_store/store_written_version_cases.dart' as c_16;
import '../library_store/store_trash_at_start_cases.dart' as c_19;
import '../library_store/summaries_written_back_cases.dart' as c_17;
import '../library_store/watch_to_canvas_counts_cases.dart' as c_18;

void main() {
  suiteGroup('cloud_sender_access_lost_reads', c_0.main);
  suiteGroup('cloud_sender_admission', c_1.main);
  suiteGroup('cloud_sender_calls_out_rules', c_2.main);
  suiteGroup('cloud_sender', c_3.main);
  suiteGroup('cloud_sender_model', c_4.main);
  suiteGroup('cloud_sender_reorder_cost', c_5.main);
  suiteGroup('drive_lost_answer', c_6.main);
  suiteGroup('drive_runs', c_7.main);
  suiteGroup('drive_server_comparison', c_8.main);
  suiteGroup('drive_session_openings', c_9.main);
  suiteGroup('library_migration_corpus', c_10.main);
  suiteGroup('library_migration_start', c_11.main);
  suiteGroup('page_take_budget', c_12.main);
  suiteGroup('store_choices', c_13.main);
  suiteGroup('store_comparison', c_14.main);
  suiteGroup('store_viewer_words', c_15.main);
  suiteGroup('store_written_version', c_16.main);
  suiteGroup('store_trash_at_start', c_19.main);
  suiteGroup('summaries_written_back', c_17.main);
  suiteGroup('watch_to_canvas_counts', c_18.main);
}
