import 'package:test/test.dart';

import '../engine_cases.dart' as c_0;
import '../library_edit_cost_cases.dart' as c_1;
import '../memory_crash_cases.dart' as c_2;
import '../store_batch_cases.dart' as c_3;
import '../store_budget_cases.dart' as c_4;
import '../store_fields_cases.dart' as c_5;
import '../store_folders_cases.dart' as c_6;
import '../store_header_changes_cases.dart' as c_7;
import '../store_ids_cases.dart' as c_8;
import '../store_landing_count_cases.dart' as c_9;
import '../store_library_batch_cases.dart' as c_10;

void main() {
  group('engine', c_0.main);
  group('library_edit_cost', c_1.main);
  group('memory_crash', c_2.main);
  group('store_batch', c_3.main);
  group('store_budget', c_4.main);
  group('store_fields', c_5.main);
  group('store_folders', c_6.main);
  group('store_header_changes', c_7.main);
  group('store_ids', c_8.main);
  group('store_landing_count', c_9.main);
  group('store_library_batch', c_10.main);
}
