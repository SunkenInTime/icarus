import 'package:test/test.dart';

import '../store_migration_cases.dart' as c_0;
import '../store_outcome_cases.dart' as c_1;
import '../store_put_strategy_cases.dart' as c_2;
import '../store_step_count_cases.dart' as c_4;
import '../store_cases.dart' as c_5;
import '../store_unreadable_cases.dart' as c_6;
import '../store_written_cases.dart' as c_7;
import '../sync_face_unread_cases.dart' as c_8;
import '../trash_side_list_readers_cases.dart' as c_9;
import '../whole_read_cost_cases.dart' as c_10;
import '../store_put_pages_cases.dart' as c_11;
import '../local_ops_cases.dart' as c_12;
import '../local_model_cases.dart' as c_13;
import '../draft_cases.dart' as c_14;

void main() {
  group('store_migration', c_0.main);
  group('store_outcome', c_1.main);
  group('store_put_strategy', c_2.main);
  group('store_step_count', c_4.main);
  group('store', c_5.main);
  group('store_unreadable', c_6.main);
  group('store_written', c_7.main);
  group('sync_face_unread', c_8.main);
  group('trash_side_list_readers', c_9.main);
  group('whole_read_cost', c_10.main);
  group('store_put_pages', c_11.main);
  group('local_ops', c_12.main);
  group('local_model', c_13.main);
  group('draft', c_14.main);
}
