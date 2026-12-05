import 'suite_isolation.dart';

import '../library_store/adopt_request_kept_cases.dart' as c_0;
import '../library_store/cloud_sender_arrival_order_cases.dart' as c_1;
import '../library_store/cloud_sender_calls_out_cases.dart' as c_2;
import '../library_store/cloud_sender_live_cases.dart' as c_3;
import '../library_store/cloud_sender_ordering_cases.dart' as c_4;
import '../library_store/live_hand_off_cost_cases.dart' as c_5;
import '../library_store/old_work_move_cases.dart' as c_6;
import '../library_store/older_live_result_cases.dart' as c_7;
import '../library_store/own_delete_retiring_cases.dart' as c_8;
import '../library_store/read_governor_open_cases.dart' as c_9;
import '../library_store/sender_restart_cases.dart' as c_10;
import '../library_store/stall_exits_cases.dart' as c_11;
import '../library_store/store_access_lost_cases.dart' as c_12;
import '../library_store/store_corpus_cases.dart' as c_13;
import '../library_store/store_keep_cases.dart' as c_14;
import '../library_store/store_owned_open_cases.dart' as c_15;
import '../library_store/store_pictures_cases.dart' as c_16;
import '../library_store/store_save_rows_cases.dart' as c_17;
import '../library_store/store_try_again_cases.dart' as c_18;
import '../library_store/summary_parity_cases.dart' as c_19;
import '../library_store/tile_rendering_cases.dart' as c_20;

void main() {
  suiteGroup('adopt_request_kept', c_0.main);
  suiteGroup('cloud_sender_arrival_order', c_1.main);
  suiteGroup('cloud_sender_calls_out', c_2.main);
  suiteGroup('cloud_sender_live', c_3.main);
  suiteGroup('cloud_sender_ordering', c_4.main);
  suiteGroup('live_hand_off_cost', c_5.main);
  suiteGroup('old_work_move', c_6.main);
  suiteGroup('older_live_result', c_7.main);
  suiteGroup('own_delete_retiring', c_8.main);
  suiteGroup('read_governor_open', c_9.main);
  suiteGroup('sender_restart', c_10.main);
  suiteGroup('stall_exits', c_11.main);
  suiteGroup('store_access_lost', c_12.main);
  suiteGroup('store_corpus', c_13.main);
  suiteGroup('store_keep', c_14.main);
  suiteGroup('store_owned_open', c_15.main);
  suiteGroup('store_pictures', c_16.main);
  suiteGroup('store_save_rows', c_17.main);
  suiteGroup('store_try_again', c_18.main);
  suiteGroup('summary_parity', c_19.main);
  suiteGroup('tile_rendering', c_20.main);
}
