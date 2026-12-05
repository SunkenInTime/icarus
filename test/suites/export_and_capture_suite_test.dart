import 'suite_isolation.dart';

import '../capture_container_cases.dart' as c_0;
import '../capture_geometry_cases.dart' as c_1;
import '../capture_images_cases.dart' as c_2;
import '../capture_waits_for_pictures_cases.dart' as c_3;
import '../export_save_path_cases.dart' as c_4;
import '../ffmpeg_video_encoder_cases.dart' as c_5;
import '../offscreen_capture_route_cases.dart' as c_6;
import '../quicktime_animation_cases.dart' as c_7;
import '../screenshot_view_cases.dart' as c_8;
import '../transparent_screenshot_preference_cases.dart' as c_9;
import '../video_export_navigation_failure_cases.dart' as c_10;
import '../video_export_quality_cases.dart' as c_11;
import '../video_export_source_cases.dart' as c_12;
import '../video_export_timing_cases.dart' as c_13;
import '../video_exporter_sink_cases.dart' as c_14;

void main() {
  suiteGroup('capture_container', c_0.main);
  suiteGroup('capture_geometry', c_1.main);
  suiteGroup('capture_images', c_2.main);
  suiteGroup('capture_waits_for_pictures', c_3.main);
  suiteGroup('export_save_path', c_4.main);
  suiteGroup('ffmpeg_video_encoder', c_5.main);
  suiteGroup('offscreen_capture_route', c_6.main);
  suiteGroup('quicktime_animation', c_7.main);
  suiteGroup('screenshot_view', c_8.main);
  suiteGroup('transparent_screenshot_preference', c_9.main);
  suiteGroup('video_export_navigation_failure', c_10.main);
  suiteGroup('video_export_quality', c_11.main);
  suiteGroup('video_export_source', c_12.main);
  suiteGroup('video_export_timing', c_13.main);
  suiteGroup('video_exporter_sink', c_14.main);
}
