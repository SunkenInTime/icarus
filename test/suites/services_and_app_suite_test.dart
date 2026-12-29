import 'suite_isolation.dart';

import '../color_picker_painting_cases.dart' as c_40;
import '../eased_route_transition_cases.dart' as c_17;
import '../still_while_covered_cases.dart' as c_18;
import '../onboarding/intro_screens_cases.dart' as c_0;
import '../onboarding/launch_intro_cases.dart' as c_1;
import '../onboarding/splash_without_wordmark_cases.dart' as c_2;
import '../onboarding/wordmark_glyphs_cases.dart' as c_3;
import '../services/cloud_usage_meter_cases.dart' as c_4;
import '../services/debug_report_context_cases.dart' as c_5;
import '../services/debug_report_home_cases.dart' as c_6;
import '../services/dropped_drawing_report_cases.dart' as c_7;
import '../services/product_metrics_cases.dart' as c_9;
import '../services/report_without_emails_cases.dart' as c_10;
import '../share/share_link_copy_cases.dart' as c_11;
import '../startup/app_instance_cases.dart' as c_12;
import '../startup/auth_options_cases.dart' as c_13;
import '../strategy/copied_page_check_cases.dart' as c_14;
import '../startup_watch_cases.dart' as c_15;
import '../startup/second_instance_args_cases.dart' as c_16;

void main() {
  suiteGroup('color_picker_painting', c_40.main);
  suiteGroup('eased_route_transition', c_17.main);
  suiteGroup('still_while_covered', c_18.main);
  suiteGroup('splash_without_wordmark', c_2.main);
  suiteGroup('intro_screens', c_0.main);
  suiteGroup('launch_intro', c_1.main);
  suiteGroup('wordmark_glyphs', c_3.main);
  suiteGroup('cloud_usage_meter', c_4.main);
  suiteGroup('debug_report_context', c_5.main);
  suiteGroup('debug_report_home', c_6.main);
  suiteGroup('dropped_drawing_report', c_7.main);
  suiteGroup('product_metrics', c_9.main);
  suiteGroup('report_without_emails', c_10.main);
  suiteGroup('share_link_copy', c_11.main);
  suiteGroup('app_instance', c_12.main);
  suiteGroup('auth_options', c_13.main);
  suiteGroup('copied_page_check', c_14.main);
  suiteGroup('startup_watch', c_15.main);
  suiteGroup('second_instance_args', c_16.main);
}
