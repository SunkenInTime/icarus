import 'suite_isolation.dart';

import '../replay_ability_catalog_cases.dart' as c_0;
import '../replay_capture_cases.dart' as c_1;
import '../replay_dock_cases.dart' as c_2;
import '../replay_document_cases.dart' as c_3;
import '../replay_doors_cases.dart' as c_4;
import '../replay_drawing_cases.dart' as c_5;
import '../replay_files_cases.dart' as c_6;
import '../replay_frame_cases.dart' as c_7;
import '../replay_library_provider_cases.dart' as c_8;
import '../replay_map_projection_cases.dart' as c_9;
import '../replay_round_events_cases.dart' as c_10;
import '../replay_tile_cases.dart' as c_11;
import '../replay_watch_cases.dart' as c_12;
import '../replay_weapons_cases.dart' as c_13;

void main() {
  suiteGroup('replay_ability_catalog', c_0.main);
  suiteGroup('replay_capture', c_1.main);
  suiteGroup('replay_dock', c_2.main);
  suiteGroup('replay_document', c_3.main);
  suiteGroup('replay_doors', c_4.main);
  suiteGroup('replay_drawing', c_5.main);
  suiteGroup('replay_files', c_6.main);
  suiteGroup('replay_frame', c_7.main);
  suiteGroup('replay_library_provider', c_8.main);
  suiteGroup('replay_map_projection', c_9.main);
  suiteGroup('replay_round_events', c_10.main);
  suiteGroup('replay_tile', c_11.main);
  suiteGroup('replay_watch', c_12.main);
  suiteGroup('replay_weapons', c_13.main);
}
