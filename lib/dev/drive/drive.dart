// The verification driver: plays a JSON script against the running app, the
// way a user would use it, and checks what a user would notice after every
// step. Compiled in only with --dart-define=ICARUS_DRIVE=true; run it with
// tool/drive/run.ps1, which says how.
//
// Every run checks, without the script asking:
// - Flutter errors the app reports, including a canvas whose coordinates
//   something replaced (CanvasCoordinates checks after every frame in
//   driver builds).
// - Agents and lineup ends drawn somewhere other than where their saved
//   positions put them (misplacedItems), after every step and through every
//   soak. Agents with a view cone or circle aren't checked yet.
// - Cloud work that never settles, in waitSettled.
// - Steps that fail.
// The log ends with a SUMMARY line saying CLEAN or PROBLEMS; tool/drive/
// run.ps1 reads it, since the app's exit code can't be trusted.
//
// A step is one JSON object; the key that names it comes first. In any
// string, "{run}" becomes this run's id (ICARUS_DRIVE_RUN), so names and
// item ids are new each run: the server refuses an id it already holds.
// "{out}" becomes the run's output folder and "{here}" the script's own.
// A step with "optional": true that fails is logged and not counted.
//
// Waiting and checking
//   {"wait": s}                        sleep s seconds
//   {"soak": s}                        sleep s seconds, checking items every 250 ms
//   {"waitText": t, "gone": b?, "seconds": n?}
//   {"waitSettled": s}                 cloud queue and uploads empty, synced
//   {"waitFile": path, "seconds": n?}
//   {"signal": name} / {"waitSignal": name, "seconds": n?}
//                                      between two instances (ICARUS_DRIVE_SIGNALS)
// Input, the way a mouse and keyboard deliver it
//   {"tapText": t, "nth": n?, "button": "secondary"?}
//   {"tapKey": valueKey, "nth": n?}    {"tapIcon": name, "nth": n?}
//   {"tapAt": [x, y], "hold": s?}      {"hoverAt": [x, y]}  {"backButton": [x, y]}
//   {"tapDoor": id}  {"hoverDoor": id}  the middle of a map door's bar
//                                      hold: seconds down, for a long press
//   {"tapWords": t, "nth": n?, "times": k?, "touch": b?, "button": "secondary"?}
//                                      where a longer text draws t, such as an
//                                      address in a text box, on t's first line;
//                                      times 2 is a double-click, touch a finger
//   {"hoverWords": t}                  {"dragWords": t, "by": [dx, dy]}
//   {"dragAt": [x1, y1, x2, y2]}       {"path": [[x, y], ...], "held": png?}
//                                      held: a shot before letting go
//   {"scrollAt": [x, y, dy]}  {"scrollTo": t, "at": [x, y]} wheels until t taps  {"key": name}  {"keyCombo": [names]}
//   {"panScroll": [x, y, dy, ms]}      a trackpad swipe of dy over ms, then
//                                      lets go so the list flings, as on a Mac
//   {"holdKey": name}  {"letGoKey": name}  a key held across other steps
//   {"resize": [w, h]}                 the window
//   {"typeText": t}                    replaces the text in the last text field
// Editor content
//   {"addAgent": id, "at": [x, y]?, "agent": "jett"?, "cone": "viewCone90"?, "facing": degrees?, "length": n?, "enemy": b?}
//   {"addHighTide": id, "at": [x, y], "wall": [[dx, dy], ...]?}
//   {"addSmoke": id, "at": [x, y]}     {"addText": id, "at": [x, y], "text": t?}
//   {"setCaption": id, "text": t}      {"setWeapon": id, "weapon": name}  {"setWallPath": id, "path": [[x, y], ...]}
//   {"addUtility": id, "type": name, "at": [x, y], "door": id?, "zone": b?}
//                                      spike, customRectangle, customCircle
//   {"addImage": path, "at": [x, y]}   {"addLineup": n, "legacy": b?}  two lineups, ids
//                                      lo1{n}, lo2{n}; legacy ones share one id per lineup
//   {"addAbility": id, "agent": name, "slot": n, "at": [x, y], "facing": degrees?}
//   {"dragAgent": id, "by": [dx, dy], "steps": n?}  {"hoverAgent": id}
//   {"dragAgent": id, "toWorld": [x, y], "held": shot?}  shot: saved before letting go
//                                      drops the middle of any placed item at this
//                                      point of the canvas as drawn, 1778 by 1000;
//                                      the id lastImage is the newest picture
// Library and cloud
//   {"signIn": true}                   ICARUS_DRIVE_EMAIL / ICARUS_DRIVE_PASSWORD
//   {"refreshSession": true}           refreshes the sign-in, as Supabase does about once an hour
//   {"reconnect": true}                drops the cloud connection and dials it again
//   {"newLocal": map, "name": n}       {"newCloud": name, "map": m?}
//   {"newCloudFolder": name}           {"openCloudFolder": name}
//   {"outboxWrites": b}                with false, the outbox refuses writes
//   {"dropOpenPage": 1}                the open local page leaves the library
//   {"shareLink": role, "file": path}  makes a link to the open strategy and
//                                      writes its code to the file
//   {"openShareLink": path}            opens the link whose code is in the file
//   {"importReplay": path}             {"fakeSaveDir": dir, "as": name?}
//   {"openReplay": path}               adds it as Add Replay does and opens it
//   {"seekReplay": ms}                 pauses the open replay at ms
//                                      answers save dialogs, typing name if given
//   {"fakePick": path}                 answers open dialogs with this file
//   {"dropFiles": [paths], "at": [x, y]}  dropped from Explorer
//   {"exportIca": path}                {"importIca": path}
// Pictures
//   {"expectPicturesIn": dir}          fails unless the open strategy's pictures
//                                      are in a folder under dir
//   {"clipboard": path, "file": b?}    puts a bitmap on the Windows clipboard as
//                                      a screenshot does; with file, copies the
//                                      file as Explorer does
//   {"openLineup": linkId}             the lineup's media dialog
//   {"mark": name}                     starts a clock
//   {"watchPicture": name, "gone": t?} logs the time since mark name when a
//                                      pasted picture is first drawn, once text
//                                      t has left the screen; runs behind the
//                                      next steps
//   {"watchFrames": true}  {"watchFrames": false, "tag": t}
//                                      keeps frames coming, then logs the worst
//                                      gap between two of them
// Recording
//   {"shot": png}                      {"burst": prefix, "count": n?, "every": ms?,
//                                       "during": step?}  shots while step runs, each logged with the page transition's progress
//   {"slowMotion": k}  {"intro": name}  k times slower, 1 is real speed; shows onboarding or splash
//   {"logWalls": tag}                  every ability's position and wall path
//   {"logUtilities": tag}              every utility's type, position and door
//   {"logDoors": tag}                  the map doors changed on the page
//   {"logCoords": tag}                 {"logPage": tag}  {"probe": tag}  {"texts": 1}
//   {"logCaptions": tag}  {"logCard": tag}  {"logWeapons": tag}  every caption; the open card; weapons
//   {"logLineups": tag}                {"logImages": tag}  {"rememberPage": tag}  {"expectPage": tag, "changed": b?}  fails unless the page's items are as remembered, or with changed, unless they are not
//   {"framesStart": 1} / {"framesLog": tag}   frame build and raster times between
//                                      them: p50, p90, p99, worst, in ms
//   {"expectText": t, "count": n}      fails unless t is on screen n times  {"expectTopRoute": name}  unless no route covers name
//   {"expectSelected": n}              fails unless n items are selected
//   {"expectOpened": [urls]}           fails unless these are the links opened so
//                                      far, in order; a run opens no browser
//   {"expectEditing": b}               fails unless a text field has the keyboard,
//                                      or with false, unless none has
//   {"logTexts": tag}                  every text box's position, width and text
//   {"expectAgents": n}  {"expectDead": n}  n agents on the page, n dead
//   {"expectInView": n, "only": id?,   fails unless n items are drawn, all of
//    "middles": b?}                    them in the map's view; logs their outlines.
//                                      With only, checks that item, and the page
//                                      can have more. With middles, only each
//                                      item's middle has to be in view
//   {"expectOnMapLine": id}            fails unless the agent or ability's dot is
//                                      on a line the map draws; logs how far off
//   {"expectOpacity": id, "percent": n, "seconds": s?}
//                                      fails unless the shape is drawn at n
//                                      percent, waiting up to s seconds for it
//   {"expectTag": id, "color": hex?, "seconds": s?}
//                                      fails unless the text box or picture's tag
//                                      is this color, six lowercase hex digits,
//                                      or gray without one; lastImage as above
//   {"expectItem": id, "gone": b?, "seconds": s?}  fails unless the item is on the page; gone flips it; waits up to s
//   {"expectRow": id, "gone": b?, "copy": b?, "version": n?}  the same for the server's copy of the page; copy: a copy of id
//   {"sendRow": id, "kind": k, "data": {}, "version": n?}  adds or replaces a row as another build writes it
//   {"expectImages": n, "lineups": m?} fails unless n pictures are on the page, m in lineups
//   {"exit": 1}
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' show showDialog;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import 'package:icarus/collab/cloud_strategy_copy_box.dart';
import 'package:icarus/providers/in_app_debug_provider.dart';
import 'package:icarus/providers/collab/cloud_copy_scope_provider.dart';
import 'package:icarus/collab/cloud_results.dart' show DecodedRows;
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus/library_store/cloud_sender_provider.dart';
import 'package:icarus/library_store/library_migration_start.dart'
    show tryStoreAgainProvider;
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/held_reads.dart';
import 'package:icarus/strategy/store_choices.dart';
import 'package:icarus/strategy/strategy_page_source.dart'
    show storeOwnedProvider;
import 'package:icarus/widgets/store_waits_gate.dart';
import 'package:icarus_library/icarus_library.dart'
    show KeptHere, LibraryOpen, LibraryStore, ResultPoint;
import 'package:icarus/collab/cloud_media_models.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/const/weapons.dart';
import 'package:icarus/const/page_copy_id.dart';
import 'package:icarus/collab/convex_client.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/map_doors.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/dev/drive/drive_checks.dart';
import 'package:icarus/dev/drive/drive_frames.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/dev/drive/drive_cloud_store.dart';
import 'package:icarus/library_store/slowed_engine.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/open_seen.dart';
import 'package:icarus/strategy_view.dart';
import 'package:icarus/dev/drive/drive_library_store.dart';
import 'package:icarus/dev/drive/drive_library_timings.dart';
import 'package:icarus/dev/drive/drive_load_copy_cost.dart';
import 'package:icarus/dev/drive/drive_page_assets.dart';
import 'package:icarus/dev/drive/drive_page_take.dart';
import 'package:icarus/dev/drive/drive_page_listening.dart';
import 'package:icarus/dev/drive/drive_page_watch.dart';
import 'package:icarus/dev/drive/drive_screens.dart';
import 'package:icarus/dev/drive/clickable.dart';
import 'package:icarus/interactive_map.dart';
import 'package:icarus/onboarding/launch_intro.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/services/guarded_sign_out.dart';
import 'package:icarus/providers/canvas_selection_provider.dart';
import 'package:icarus/providers/collab/cloud_media_cache_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart';
import 'package:icarus/providers/collab/remote_library_provider.dart';
import 'package:icarus/providers/collab/held_page_watch.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/folder_provider.dart';
import 'package:icarus/providers/caption_card_provider.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/interrupted_placement.dart';
import 'package:icarus/widgets/map_door_layer.dart';
import 'package:icarus/widgets/draggable_widgets/caption_menu.dart';
import 'package:icarus/widgets/canvas_selection_layer.dart';
import 'package:icarus/widgets/editor_operation_scope.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/map_lines_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/replay_library_provider.dart';
import 'package:icarus/providers/library_navigation_provider.dart';
import 'package:icarus/widgets/replay/replay_dock.dart';
import 'package:icarus/widgets/replay/replay_library_content.dart';
import 'package:icarus/const/app_navigator.dart';
import 'package:icarus/const/routes.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/widgets/mouse_navigation.dart';
import 'package:icarus/widgets/folder_navigator.dart';
import 'package:icarus/providers/strategy_opening_provider.dart';
import 'package:icarus/providers/screen_zoom_provider.dart';
import 'package:icarus/providers/share_link_provider.dart';
import 'package:icarus/providers/community_provider.dart';
import 'package:icarus/share/current_share_origin.dart';
import 'package:icarus/widgets/community/community_link.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart'
    hide PageTransitionState;
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/text_provider.dart';
import 'package:icarus/providers/transition_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/share/share_link_format.dart';
import 'package:icarus/strategy/strategy_import_export.dart';
import 'package:icarus/widgets/dialogs/create_lineup_dialog.dart';
import 'package:icarus/widgets/draggable_widgets/agents/agent_widget.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/canvas_shows.dart';
import 'package:icarus/services/image_file_name.dart' show strategyFolderPath;
import 'package:icarus/services/strategy_folders.dart';
import 'package:icarus/library_store/canvas_units.dart' show cloneStrategy;
import 'package:path/path.dart' as path;
import 'package:shadcn_ui/shadcn_ui.dart';
// The driver alone swaps the platform's launcher; the app uses url_launcher.
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;
import 'package:window_manager/window_manager.dart';
import 'package:icarus/dev/drive/drive_desktop_steps.dart';
import 'package:icarus/dev/drive/drive_host.dart';

/// Starts the script in ICARUS_DRIVE_SCRIPT, if there is one, once the app
/// is up. Call it after runApp.
void startDrive() {
  final host = DriveHost.open();
  if (host == null) return;
  _host = host;
  _ignoreOsFocus();
  UrlLauncherPlatform.instance = _RecordingUrlLauncher();
  _runId = host.run;
  _out = host.out;
  _here = host.here;
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    _flutterErrors++;
    _log(
      'FLUTTER-ERROR ${_describe(details.exception)} '
      '@ ${_lines('${details.stack ?? ''}', 8, ' | ')}',
    );
    previous?.call(details);
  };
  _runFrames.start();
  host.saveLogWhenAsked(_flush);
  unawaited(_play(host));
}

final _runFrames = RunFrames();

var _stopsSeen = 0;

void _recoverStops(ProviderContainer c) {
  var recovering = false;
  c.listen<LibraryStoreState>(libraryStoreProvider, (_, next) {
    if (next is! LibraryStoreStopped || recovering) return;
    recovering = true;
    _stopsSeen++;
    final stopped = DateTime.now();
    _log('STORESTOP $_stopsSeen saving stopped: ${next.failure}');
    unawaited(() async {
      for (var press = 1; press <= 10; press++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        await c.read(tryStoreAgainProvider)();
        final after = c.read(libraryStoreProvider);
        _log('STORE pressed Try again ($press): ${after.runtimeType}');
        if (after is LibraryStoreReady) {
          _log('STORERECOVERED $_stopsSeen after '
              '${DateTime.now().difference(stopped).inMilliseconds} ms');
          break;
        }
      }
      recovering = false;
    }());
  });
}

late final DriveHost _host;
String _runId = '';
String _out = '.';
String _here = '.';
final _entries = <String>[];
final _rememberedPages = <String, String>{};
var _flutterErrors = 0;
var _failedSteps = 0;
final _delayedLinks = <Future<void>>[];
final _linksOpening = <Future<void>>[];
var _steps = 0;
final _afterChecks = <Map<String, dynamic>>[];
var _checked = false;
final _misplaced = <String>{};
final _unjudgedPages = <String>{};
final _cloudStore = CloudStoreLog();

void _logCloudStore(List<CloudStoreLine> lines) {
  for (final line in lines) {
    if (line.problem) _failedSteps++;
    _unjudgedPages.addAll(line.unjudgedPages);
    _log(line.problem ? 'FAIL ${line.text}' : line.text);
  }
}

final _frameTimings = <ui.FrameTiming>[];

void _log(String line) =>
    _entries.add('${DateTime.now().toIso8601String().substring(11, 23)} $line');

final class _CloseAsked with WindowListener {
  @override
  void onWindowClose() {
    _log('WINDOW asked to close');
    _host.writeLogNow('${_entries.join('\n')}\n');
  }
}

Future<void> _flush() async {
  final text = '${_entries.join('\n')}\n';
  if (DriveHost.desktop) {
    _host.writeLogNow(text);
  } else {
    await _host.writeLog(text);
  }
}

/// What went wrong, in full: a release build's FlutterError prints only its
/// first line.
String _describe(Object error) {
  if (error is! FlutterError) return _lines('$error', 3, ' / ');
  return [
    for (final node in error.diagnostics)
      if (node.value case final List<Object> parts) parts.join() else '$node'
  ].join(' / ');
}

String _lines(String text, int count, String joiner) =>
    text.split('\n').take(count).join(joiner);

var _reports = 0;
final _reportsSeen = <String, int>{};

void _logReports(ProviderContainer c) {
  void take(List<DebugLogEntry> entries) {
    final before = _reports;
    for (final entry in entries) {
      if (entry.level == DebugLogLevel.info) continue;
      final key =
          '${entry.timestamp.microsecondsSinceEpoch} ${entry.dedupeKey}';
      final seen = _reportsSeen[key] ?? 0;
      if (entry.repeatCount <= seen) continue;
      _reportsSeen[key] = entry.repeatCount;
      _reports += entry.repeatCount - seen;
      if (seen > 0) continue;
      _log(
        'REPORT ${entry.levelLabel} ${entry.source ?? '-'}: ${entry.message}'
        '${entry.errorText == null ? '' : ' (${entry.errorText})'}'
        '${entry.stackTrace == null ? '' : ' @ ${_lines(entry.stackTrace!, 8, ' | ')}'}',
      );
    }
    if (_reports != before && DriveHost.desktop) {
      _host.writeLogNow('${_entries.join('\n')}\n');
    }
  }

  take(c.read(inAppDebugProvider));
  c.listen<List<DebugLogEntry>>(inAppDebugProvider, (_, next) => take(next));
}

Future<void> _play(DriveHost host) async {
  await Future<void>.delayed(const Duration(seconds: 6));
  final List<Object?> steps;
  try {
    steps = jsonDecode(await host.readScript()) as List;
  } catch (error) {
    _log('FAIL reading ${host.script}: $error');
    _log(
      'SUMMARY steps=0 failed=1 flutterErrors=0 misplaced=0 unjudged=0 '
      'PROBLEMS',
    );
    await _flush();
    host.quit(0);
    return;
  }
  _log('RUN $_runId ${host.script}');
  _logReports(appProviderContainer);
  if (DriveHost.desktop) windowManager.addListener(_CloseAsked());
  _countLibraryBoxEvents();
  _log(await firstFrameLine(appProviderContainer));
  try {
    for (final raw in steps) {
      if (raw is! Map<String, dynamic> || raw.isEmpty) {
        _failedSteps++;
        _log('FAIL not a step: ${jsonEncode(raw)}');
        continue;
      }
      final step = _expand(raw) as Map<String, dynamic>;
      if (step['exit'] != null) break;
      final started = DateTime.now();
      _steps++;
      try {
        await _run(step);
        _log(
          'ok ${jsonEncode(step)} '
          '(${DateTime.now().difference(started).inMilliseconds} ms)',
        );
      } catch (error, stack) {
        if (step['optional'] == true) {
          _log('SKIP ${jsonEncode(step)}: $error');
        } else {
          _failedSteps++;
          _log(
              'FAIL ${jsonEncode(step)}: $error @ ${_lines('$stack', 8, ' | ')}');
        }
      }
      try {
        await _checkItems();
      } catch (error) {
        _failedSteps++;
        _log('FAIL checking items: $error');
      }
      _logScreensIfChanged('step $_steps');
      _logCloudStore(_cloudStore.drain(appProviderContainer));
      await _flush();
    }
  } finally {
    if (HeldReads.holding) {
      final waiting = HeldReads.waiting;
      HeldReads.release();
      _log('CLOUDSTORE reads still held when the steps ended were released: '
          '$waiting waiting live results go in');
    }
  }
  final cloudEnd =
      _cloudStore.end(appProviderContainer, lastStep: DateTime.now());
  await Future.wait(_pictureWatches);
  await Future.wait(_delayedLinks);
  await Future.wait(_linksOpening);
  _logCloudStore(await cloudEnd);
  _log(_runFrames.stop());
  _log(buildsLine());
  final refusals =
      appProviderContainer.read(canvasShowsProvider.notifier).refusals;
  int counted(String what) => refusals.where((r) => r.what == what).length;
  _log('CANVAS nothing shown ${counted('nothing shown')} times, a click '
      'ignored during an open ${counted('click ignored during an open')} '
      'times, an edit reaching the canvas during an open '
      '${counted('edit during an open')} times');
  for (final refusal in refusals) {
    _log('CANVAS $refusal');
  }
  try {
    if (await closeStoreLine(appProviderContainer) case final line?) {
      if (line.startsWith('FAIL')) _failedSteps++;
      _log(line);
    }
  } catch (error) {
    _failedSteps++;
    _log('FAIL closing the store: $error');
    _logCloudStore(_cloudStore.closeFailed(appProviderContainer, error));
  }
  _logCloudStore(await _cloudStore.readBack(appProviderContainer));
  _checked = true;
  for (final step in _afterChecks) {
    _steps++;
    try {
      await _run(step);
      _log('ok after the checks ${jsonEncode(step)}');
    } catch (error, stack) {
      _failedSteps++;
      _log('FAIL after the checks ${jsonEncode(step)}: $error @ '
          '${_lines('$stack', 8, ' | ')}');
      break;
    }
  }
  final problems = _flutterErrors + _failedSteps + _misplaced.length;
  _log('REPORTS $_reports made during the run, not counted as problems');
  _log(
    'SUMMARY steps=$_steps failed=$_failedSteps '
    'flutterErrors=$_flutterErrors misplaced=${_misplaced.length} '
    'unjudged=${_unjudgedPages.length} '
    '${problems == 0 ? 'CLEAN' : 'PROBLEMS'}',
  );
  await _flush();
  if (steps.any((step) => step is Map && step['exit'] != null)) host.quit(0);
}

var _libraryLogged = <String>[];
var _pagesBarLogged = <String>[];
void _logLibrary(String label, List<String> library) {
  _libraryLogged = library;
  _log('LIBRARY $label ${library.length} on screen');
  for (final line in library) {
    _log('LIBRARY $label $line');
  }
}

void _logPagesBar(String label, List<String> bar) {
  _pagesBarLogged = bar;
  _log('PAGESBAR $label ${bar.isEmpty ? 'none' : bar.join(' | ')}');
}

var _buildsLogged = '';

void _countLibraryBoxEvents() {
  final [strategies, folders] = const LocalLibrary().boxEvents();
  strategies.listen((id) {
    countLibraryBoxEvent('strategies-box');
    if (id == appProviderContainer.read(strategyProvider).strategyId) {
      countLibraryBoxEvent('open-strategy-box');
    }
  });
  folders.listen((_) => countLibraryBoxEvent('folders-box'));
}

void _logScreensIfChanged(String label) {
  final library = libraryOnScreen();
  if (!listEquals(library, _libraryLogged)) _logLibrary(label, library);
  final bar = pagesBarOnScreen();
  if (!listEquals(bar, _pagesBarLogged)) _logPagesBar(label, bar);
  final builds = buildCounts();
  if (builds != _buildsLogged) {
    _buildsLogged = builds;
    _log('BUILDS $label $builds');
  }
}

Object? _expand(Object? value) => switch (value) {
      String() => value
          .replaceAll('{run}', _runId)
          .replaceAll('{out}', _out)
          .replaceAll('{here}', _here),
      List() => [for (final item in value) _expand(item)],
      Map() => {
          for (final entry in value.entries)
            entry.key as String: _expand(entry.value),
        },
      _ => value,
    };

Future<void> _checkItems() async {
  await _frames();
  if (misplacedItems(appProviderContainer).isEmpty) return;
  await Future<void>.delayed(const Duration(milliseconds: 300));
  await _frames();
  for (final line in misplacedItems(appProviderContainer)) {
    if (_misplaced.add(line)) _log('MISPLACED $line');
  }
}

Future<PageTransitionState> _shot(String path) async {
  await _frames();
  final transition = appProviderContainer.read(transitionProvider);
  final view = RendererBinding.instance.renderViews.first;
  final layer =
      // The root layer is what the window shows.
      // ignore: invalid_use_of_protected_member
      view.debugLayer as OffsetLayer? ?? (view.layer as OffsetLayer);
  final image = await layer.toImage(
    Offset.zero & (view.size * view.flutterView.devicePixelRatio),
  );
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  await _host.writeBytes(path, bytes!.buffer.asUint8List());
  return transition;
}

void _pressMouse(Offset at, {int buttons = kPrimaryMouseButton}) {
  final pointer = _pointer++;
  final binding = GestureBinding.instance;
  _addMouse(pointer, at);
  binding.handlePointerEvent(PointerHoverEvent(
    pointer: pointer,
    kind: PointerDeviceKind.mouse,
    position: at,
  ));
  binding.handlePointerEvent(PointerDownEvent(
    pointer: pointer,
    kind: PointerDeviceKind.mouse,
    buttons: buttons,
    position: at,
  ));
  binding.handlePointerEvent(PointerUpEvent(
    pointer: pointer,
    kind: PointerDeviceKind.mouse,
    position: at,
  ));
}

Future<void> _mapThenOpen(Map<String, dynamic> step) async {
  final c = appProviderContainer;
  final strategies = c.read(strategyProvider.notifier);
  final repository = c.read(convexStrategyRepositoryProvider);
  final listing = c.listen(cloudStrategiesProvider, (_, __) {});
  String idOf(String name) =>
      (c.read(cloudStrategiesProvider).valueOrNull ?? const [])
          .firstWhere((entry) => entry.strategy.name == name)
          .strategy
          .id;
  bool listed(String name) =>
      (c.read(cloudStrategiesProvider).valueOrNull ?? const [])
          .any((entry) => entry.strategy.name == name);
  await _waitFor(
    () =>
        listed(step['mapThenOpen'] as String) && listed(step['from'] as String),
    30,
  );
  final opened = idOf(step['mapThenOpen'] as String);
  final left = idOf(step['from'] as String);
  listing.close();
  final runs = (step['runs'] ?? 50) as int;
  final byBackButton = (step['by'] ?? 'back') == 'back';
  final targets = [
    for (final name in (step['maps'] as List).cast<String>())
      MapValue.values.byName(name),
  ];
  final restAt = _point(step, 'restAt');
  final shots = step['shots'] as String?;
  String ms(int micros) => (micros / 1000).toStringAsFixed(1);
  Future<String> serverMap(String id) async =>
      (await repository.fetchShell(id)).header.mapData;
  Future<void> openAndSettle(String id) async {
    switch (
        await strategies.openCloud(id, asked: strategies.askedByTheUserNow())) {
      case Changed():
        break;
      case GaveWay():
        throw StateError('$id did not open');
    }
    await _waitFor(
      () => !c.read(strategyPageSessionProvider).isApplyingPage,
      30,
    );
    await _frames();
  }

  final outcomes = <String, int>{};
  final patchWaits = <int>[];
  final openStarts = <int>[];
  for (var run = 1; run <= runs; run++) {
    await openAndSettle(opened);
    await openAndSettle(left);
    final openedBefore = await serverMap(opened);
    final leftBefore = await serverMap(left);
    final target = targets.firstWhere(
      (map) =>
          Maps.mapNames[map] != openedBefore &&
          Maps.mapNames[map] != leftBefore &&
          map != c.read(mapProvider).currentMap,
    );
    final targetName = Maps.mapNames[target]!;
    Future<Offset> shown(String text, String shot) async {
      try {
        return clickableCenterOf(
            note: _log, (w) => _isText(w, text), what: '"$text"');
      } on StateError {
        if (shots != null) await _shot('$shots/maprace-$run-$shot.png');
        rethrow;
      }
    }

    await _tap(await shown(
      Maps.mapNames[c.read(mapProvider).currentMap]!.toUpperCase(),
      'no-map-button',
    ));
    final tile = await shown(targetName.toUpperCase(), 'no-tile');
    if (shots != null && run <= 2)
      await _shot('$shots/maprace-$run-picker.png');
    final clock = Stopwatch();
    int? patchAt;
    String? patchUnder;
    int? openAt;
    final subscription = c.listen(strategyOpQueueProvider, (_, next) {
      if (openAt == null && next.strategyPublicId == opened) {
        openAt = clock.elapsedMicroseconds;
      }
      if (patchAt != null) return;
      for (final pending in next.pending) {
        if (pending.op case StrategyPatchOp(:final payload)
            when payload['mapData'] == targetName) {
          patchAt = clock.elapsedMicroseconds;
          patchUnder = next.strategyPublicId;
        }
      }
    });
    clock.start();
    _pressMouse(tile);
    SchedulerBinding.instance.scheduleFrame();
    await SchedulerBinding.instance.endOfFrame;
    final mapAfterTap = c.read(mapProvider).currentMap;
    if (byBackButton) {
      _pressMouse(restAt, buttons: kBackMouseButton);
    } else {
      unawaited(
          strategies.openCloud(opened, asked: strategies.askedByTheUserNow()));
    }
    await _waitFor(
      () =>
          c.read(strategyProvider).strategyId == opened &&
          !c.read(strategyPageSessionProvider).isApplyingPage,
      30,
    );
    String? leftAfter;
    String? openedAfter;
    final settleBy = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(settleBy)) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      leftAfter = await serverMap(left);
      openedAfter = await serverMap(opened);
      if (leftAfter == targetName || openedAfter == targetName) break;
    }
    subscription.close();
    if (shots != null && run <= 2) await _shot('$shots/maprace-$run-after.png');
    final outcome = openedAfter == targetName
        ? 'the opened strategy took the change'
        : leftAfter == targetName
            ? 'the changed strategy kept it'
            : 'neither has it';
    outcomes[outcome] = (outcomes[outcome] ?? 0) + 1;
    if (patchAt case final at?) patchWaits.add(at);
    if (openAt case final at?) openStarts.add(at);
    _log('MAPRACE run $run (${byBackButton ? 'back button' : 'direct open'}): '
        '$left $leftBefore -> $targetName (canvas ${Maps.mapNames[mapAfterTap]} a frame after the tap); '
        'patch queued ${patchAt == null ? 'never seen' : '${ms(patchAt!)} ms after the tap, under ${patchUnder == opened ? opened : patchUnder == left ? left : patchUnder}'}; '
        'open began ${openAt == null ? 'never' : '${ms(openAt!)} ms'} after the tap; '
        '$outcome ($left $leftAfter, $opened $openedAfter)');
  }
  patchWaits.sort();
  openStarts.sort();
  String spread(List<int> values) => values.isEmpty
      ? '-'
      : 'median ${ms(values[values.length ~/ 2])} ms, worst ${ms(values.last)} ms';
  _log('MAPRACE summary (${byBackButton ? 'back button' : 'direct open'}): '
      '$runs runs; ${[
    for (final MapEntry(:key, :value) in outcomes.entries) '$key $value',
  ].join(', ')}; tap to patch queued ${spread(patchWaits)}; '
      'tap to open began ${spread(openStarts)}');
  if (step['expectTaken'] case final int expected
      when (outcomes['the opened strategy took the change'] ?? 0) != expected) {
    _failedSteps++;
    _log('FAIL mapThenOpen: the opened strategy took the change '
        '${outcomes['the opened strategy took the change'] ?? 0} times, '
        'expected $expected');
  }
}

Future<void> _cloudOpenTime(Map<String, dynamic> step) async {
  final c = appProviderContainer;
  final strategies = c.read(strategyProvider.notifier);
  final listing = c.listen(cloudStrategiesProvider, (_, __) {});
  String? idOf(String name) =>
      (c.read(cloudStrategiesProvider).valueOrNull ?? const [])
          .where((entry) => entry.strategy.name == name)
          .firstOrNull
          ?.strategy
          .id;
  final openedName = step['cloudOpenTime'] as String;
  final leftName = step['from'] as String;
  await _waitFor(() => idOf(openedName) != null && idOf(leftName) != null, 30);
  final opened = idOf(openedName)!;
  final left = idOf(leftName)!;
  listing.close();
  Future<void> openAndSettle(String id) async {
    switch (
        await strategies.openCloud(id, asked: strategies.askedByTheUserNow())) {
      case Changed():
        break;
      case GaveWay():
        throw StateError('$id did not open');
    }
    await _waitFor(
      () => !c.read(strategyPageSessionProvider).isApplyingPage,
      60,
    );
    await _frames();
  }

  final pages = (step['pages'] ?? 1) as int;
  final items = (step['items'] ?? 0) as int;
  if (items > 0) {
    await openAndSettle(opened);
    for (var page = 0; page < pages; page++) {
      if (page > 0) await _run({'addPage': true});
      await _waitFor(
        () => c.read(currentStrategyCapabilitiesProvider).canEditPages,
        60,
      );
      await _run({'fillPage': items});
    }
    await _waitFor(_settled, 180);
  }
  final runs = (step['runs'] ?? 20) as int;
  final restAt = _point(step, 'restAt');
  String ms(int micros) => (micros / 1000).toStringAsFixed(1);
  final shownAfter = <int>[];
  final reads = <int>[];
  for (var run = 1; run <= runs; run++) {
    await openAndSettle(opened);
    await openAndSettle(left);
    final clock = Stopwatch();
    int? swapped;
    int? shownAt;
    final subscriptions = [
      c.listen(
        strategyProvider.select((state) => state.strategyId),
        (_, id) {
          if (id == opened) swapped ??= clock.elapsedMicroseconds;
        },
      ),
      c.listen(canvasShowsProvider, (_, now) {
        if (now case ShowsPage(:final strategyId) when strategyId == opened) {
          shownAt ??= clock.elapsedMicroseconds;
        }
      }),
    ];
    clock.start();
    _pressMouse(restAt, buttons: kBackMouseButton);
    await _waitFor(() => swapped != null && shownAt != null, 60);
    final shown = shownAt!;
    for (final subscription in subscriptions) {
      subscription.close();
    }
    shownAfter.add(shown);
    reads.add(swapped!);
    _log('CLOUDOPEN run $run: $openedName read ${ms(swapped!)} ms after the '
        'back button, its page shown after ${ms(shown)} ms');
    await _frames();
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  shownAfter.sort();
  reads.sort();
  String spread(List<int> values) =>
      'median ${ms(values[values.length ~/ 2])} ms, worst ${ms(values.last)} ms';
  final measuredPages =
      c.read(strategyPageSessionProvider).availablePageIds.length;
  final onShownPage = c.read(agentProvider).length +
      c.read(abilityProvider).length +
      c.read(drawingProvider).elements.length +
      c.read(textProvider).length +
      c.read(placedImageProvider).images.length +
      c.read(utilityProvider).length;
  _log('CLOUDOPEN summary $openedName ($measuredPages pages, $onShownPage '
      'items on the page shown): '
      '$runs runs; back button to the read done ${spread(reads)}; to its '
      'page shown ${spread(shownAfter)}');
}

var _switchFramesWatched = false;
void Function(int frame)? _switchFrameStarted;

Future<void> _cloudSwitchTime(int runs) async {
  final c = appProviderContainer;
  final strategyId = c.read(strategyProvider).strategyId;
  final pages = c.read(strategyPageSessionProvider).availablePageIds;
  if (strategyId == null || pages.length < 2) {
    throw StateError('cloudSwitchTime needs a strategy of two pages open');
  }
  String ms(int micros) => (micros / 1000).toStringAsFixed(1);
  String page(String? id) =>
      id == null ? 'none' : 'page ${pages.indexOf(id) + 1}';
  final timings = <int, ui.FrameTiming>{};
  void heard(List<ui.FrameTiming> frames) {
    for (final frame in frames) {
      timings[frame.frameNumber] = frame;
    }
  }

  SchedulerBinding.instance.addTimingsCallback(heard);
  if (!_switchFramesWatched) {
    _switchFramesWatched = true;
    SchedulerBinding.instance.addPersistentFrameCallback((_) =>
        _switchFrameStarted?.call(SchedulerBinding
            .instance.platformDispatcher.frameData.frameNumber));
  }
  final changed = <int>[];
  final changedDrawn = <int>[];
  final shown = <int>[];
  final shownDrawn = <int>[];
  final details = <(List<(int, String)>, List<(int, int)>, int)>[];
  for (var run = 1; run <= runs; run++) {
    await _waitFor(
      () =>
          c.read(transitionProvider).phase == PageTransitionPhase.idle &&
          !c.read(strategyPageSessionProvider).isApplyingPage,
      30,
    );
    await _expectKeyFocus();
    final from = c.read(strategyPageSessionProvider).activePageId;
    if (from != pages[0] && from != pages[1]) {
      throw StateError('cloudSwitchTime switches between pages 1 and 2, and '
          'the editor is on ${page(from)}');
    }
    final to = from == pages[0] ? pages[1] : pages[0];
    final clock = Stopwatch();
    final pictureChanged = Completer<int>();
    final targetShown = Completer<int>();
    final events = <(int, String)>[];
    final frames = <(int, int)>[];
    void event(String what) => events.add((clock.elapsedMicroseconds, what));
    void note(Completer<int> moment) {
      if (!moment.isCompleted) moment.complete(clock.elapsedMicroseconds);
    }

    bool showsTarget() =>
        c.read(canvasShowsProvider.notifier).shows(strategyId, to);
    HeldPageWatch.told = (what, watched) => event('watch of ${page(watched)} '
        '$what');
    _switchFrameStarted = (frame) {
      if (!pictureChanged.isCompleted || !targetShown.isCompleted) {
        frames.add((clock.elapsedMicroseconds, frame));
      }
    };
    final subscriptions = [
      c.listen(transitionProvider.select((state) => state.phase), (_, now) {
        event('transition ${now.name}');
        final state = c.read(transitionProvider);
        if (now == PageTransitionPhase.animating && state.targetPageId == to ||
            now == PageTransitionPhase.idle && showsTarget()) {
          note(pictureChanged);
        }
      }),
      c.listen(canvasShowsProvider, (_, __) {
        event('canvas shows '
            '${page(c.read(canvasShowsProvider.notifier).pageShownOf(strategyId))}');
        if (!showsTarget()) return;
        note(targetShown);
        if (c.read(transitionProvider).phase == PageTransitionPhase.idle) {
          note(pictureChanged);
        }
      }),
      c.listen(
        remoteEditorSnapshotProvider
            .select((state) => state.valueOrNull?.activePage),
        (before, now) {
          final sameRows = before != null &&
              now != null &&
              _pageRowsOf(before) == _pageRowsOf(now);
          event('server copy of ${page(now?.page.publicId)} set, '
              '${sameRows ? 'the same revisions and rows as before' : 'changed from ${before == null ? 'none' : '${page(before.page.publicId)} ${_pageRowsOf(before)}'} to ${now == null ? 'none' : _pageRowsOf(now)}'}');
        },
      ),
      c.listen(
        strategyPageSessionProvider.select((state) => state.isApplyingPage),
        (_, now) => event(now ? 'session applying a page' : 'session applied'),
      ),
      c.listen(agentProvider, (_, __) => event('canvas agents replaced')),
    ];
    Future<int> drawnAfter(Future<int> moment) async {
      await moment;
      await WidgetsBinding.instance.endOfFrame;
      return clock.elapsedMicroseconds;
    }

    clock.start();
    _press([from == pages[0] ? 'keyD' : 'keyA']);
    final drawn = await Future.wait([
      drawnAfter(pictureChanged.future),
      drawnAfter(targetShown.future),
    ]).timeout(const Duration(seconds: 30));
    changed.add(await pictureChanged.future);
    changedDrawn.add(drawn[0]);
    shown.add(await targetShown.future);
    shownDrawn.add(drawn[1]);
    _log('CLOUDSWITCH run $run: ${page(to)} ($to); the '
        'picture changed ${ms(changed.last)} ms after the key, drawn by '
        '${ms(changedDrawn.last)} ms; the page on the canvas after '
        '${ms(shown.last)} ms, drawn by ${ms(shownDrawn.last)} ms');
    await Future<void>.delayed(const Duration(seconds: 1));
    for (final subscription in subscriptions) {
      subscription.close();
    }
    HeldPageWatch.told = null;
    _switchFrameStarted = null;
    details.add((events, frames, shown.last));
  }
  await Future<void>.delayed(const Duration(seconds: 2));
  SchedulerBinding.instance.removeTimingsCallback(heard);
  String frameWords((int, int) frame) {
    final (at, number) = frame;
    final timing = timings[number];
    return timing == null
        ? 'frame $number from ${ms(at)} ms, not timed'
        : 'frame $number from ${ms(at)} ms: build '
            '${ms(timing.buildDuration.inMicroseconds)} ms, raster '
            '${ms(timing.rasterDuration.inMicroseconds)} ms';
  }

  final swapBuilds = <int>[];
  final swapRasters = <int>[];
  for (final (index, (events, frames, swappedAt)) in details.indexed) {
    _log('CLOUDSWITCHDETAIL run ${index + 1}: ${[
      for (final (at, what) in events) '${ms(at)} $what',
    ].join('; ')} | ${frames.map(frameWords).join('; ')}');
    final swapFrame =
        frames.where((frame) => frame.$1 >= swappedAt).firstOrNull;
    if (swapFrame case (final startedAt, final number)
        when timings[number] != null) {
      final timing = timings[number]!;
      swapBuilds.add(timing.buildDuration.inMicroseconds);
      swapRasters.add(timing.rasterDuration.inMicroseconds);
      final next = frames.where((frame) => frame.$1 > startedAt).firstOrNull;
      _log('CLOUDSWITCHFRAME run ${index + 1}: the page reached the canvas at '
          '${ms(swappedAt)} ms; the first frame after it, $number, from '
          '${ms(startedAt)} ms, build ${ms(timing.buildDuration.inMicroseconds)} '
          'ms, raster ${ms(timing.rasterDuration.inMicroseconds)} ms; between '
          'the swap and the next frame${next == null ? '' : ' (from ${ms(next.$1)} ms)'}: ${[
        for (final (at, what) in events)
          if (at >= swappedAt && (next == null || at < next.$1))
            '${ms(at)} $what',
      ].join('; ')}');
    }
  }
  String spread(List<int> values) {
    if (values.isEmpty) return 'none timed';
    final sorted = [...values]..sort();
    return 'median ${ms(sorted[sorted.length ~/ 2])} ms, '
        'worst ${ms(sorted.last)} ms';
  }

  _log('CLOUDSWITCH summary $runs switches between two pages'
      '${HeldPageWatch.endDelay > Duration.zero ? ', each page watch ending '
          '${HeldPageWatch.endDelay.inMilliseconds} ms late' : ''}: key to the '
      'picture changing ${spread(changed)}, drawn ${spread(changedDrawn)}; '
      'key to the page on the canvas ${spread(shown)}, drawn '
      '${spread(shownDrawn)}; the first frame after the page reached the '
      'canvas: build ${spread(swapBuilds)}, raster ${spread(swapRasters)}');
}

String _pageRowsOf(RemotePageSnapshot snapshot) =>
    'page r${snapshot.page.revision} content r${snapshot.content.revision} '
    '${snapshot.elements.length} elements ${[
      for (final row in snapshot.elements)
        '${row.publicId}@${row.revision}${row.deleted ? 'x' : ''}',
    ].join(',')} ${snapshot.lineups.length} lineups ${[
      for (final row in snapshot.lineups)
        '${row.publicId}@${row.revision}${row.deleted ? 'x' : ''}',
    ].join(',')}';

int _markersOn(StrategyPage page) =>
    page.agentData.length + page.abilityData.length;

int _itemsIn(StrategyData strategy) => [
      for (final page in strategy.pages)
        page.agentData.length +
            page.abilityData.length +
            page.drawingData.length +
            page.textData.length +
            page.imageData.length +
            page.utilityData.length,
    ].fold(0, (sum, items) => sum + items);

StrategyPage _firstPageOf(StrategyData strategy) => ([
      ...strategy.pages,
    ]..sort((a, b) => a.sortIndex.compareTo(b.sortIndex)))
        .first;

Future<void> _openFirstFrame(Map<String, dynamic> step) async {
  final c = appProviderContainer;
  final pick = step['openFirstFrame'] as String;
  final runs = (step['runs'] ?? 10) as int;
  final openable = [
    for (final strategy in const LocalLibrary().storedStrategies)
      if (strategy.pages.isNotEmpty && _markersOn(_firstPageOf(strategy)) > 0)
        strategy,
  ]..sort((a, b) => _itemsIn(a).compareTo(_itemsIn(b)));
  final names = {for (final strategy in openable) strategy.name: 0};
  for (final strategy in openable) {
    names[strategy.name] = names[strategy.name]! + 1;
  }
  final unique = [
    for (final strategy in openable)
      if (names[strategy.name] == 1) strategy,
  ];
  if (unique.isEmpty) throw StateError('no strategy to open');
  final target = switch (pick) {
    'largest' => unique.last,
    'median' => unique[unique.length ~/ 2],
    _ => unique.firstWhere((strategy) => strategy.name == pick),
  };
  final others = [
    for (final strategy in const LocalLibrary().storedStrategies)
      if (strategy.pages.isNotEmpty && strategy.id != target.id) strategy,
  ]..sort((a, b) => _itemsIn(a).compareTo(_itemsIn(b)));
  final ahead = switch (step['ahead']) {
    null => null,
    _ when others.isEmpty =>
      throw StateError('no other strategy to open ahead of ${target.name}'),
    'median' => others[others.length ~/ 2],
    final String name => others.firstWhere((strategy) => strategy.name == name),
    _ => throw StateError('ahead names a strategy or median'),
  };
  final firstPage = _firstPageOf(target);
  final markers = _markersOn(firstPage);
  final label = '$pick (${target.pages.length} pages, '
      '${_itemsIn(target)} items, $markers markers on the first page)';
  String ms(int micros) => (micros / 1000).toStringAsFixed(1);

  final timings = <int, FrameTiming>{};
  void heard(List<FrameTiming> frames) {
    for (final frame in frames) {
      timings[frame.frameNumber] = frame;
    }
  }

  SchedulerBinding.instance.addTimingsCallback(heard);
  final clock = Stopwatch();
  var watching = false;
  int? submittedAt;
  int? frameNumber;
  bool shown() {
    final session = c.read(strategyPageSessionProvider);
    return c.read(strategyProvider).strategyId == target.id &&
        session.activePageId == firstPage.id &&
        !session.isApplyingPage &&
        mouseNavigationRouteObserver.topRoute?.settings.name ==
            Routes.strategyView &&
        c.read(agentProvider).length + c.read(abilityProvider).length ==
            markers;
  }

  SchedulerBinding.instance.addPersistentFrameCallback((_) {
    if (!watching || frameNumber != null || !shown()) return;
    frameNumber =
        SchedulerBinding.instance.platformDispatcher.frameData.frameNumber;
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => submittedAt = clock.elapsedMicroseconds,
    );
  });

  final built = <int>[];
  final painted = <int>[];
  for (var run = 1; run <= runs; run++) {
    if (c.read(strategyProvider).strategyId != null) {
      final strategies = c.read(strategyProvider.notifier);
      switch (strategies.closeStrategy(asked: strategies.askedByTheUserNow())) {
        case Changed() || GaveWay():
          break;
      }
      appNavigatorKey.currentState?.popUntil((route) => route.isFirst);
      await _seconds(1);
      await _frames();
    }
    _typeInto(target.name);
    await _waitFor(() => _countOf((w) => _isText(w, target.name)) > 0, 10);
    await Future<void>.delayed(
      step['soon'] == true
          ? const Duration(milliseconds: 250)
          : const Duration(seconds: 1),
    );
    final tile = clickableCenterOf(
      note: _log,
      (w) => _isText(w, target.name),
      what: 'the tile of ${target.name}',
    );
    final pointer = _pointer++;
    final binding = GestureBinding.instance;
    _addMouse(pointer, tile);
    binding.handlePointerEvent(
      PointerHoverEvent(
        pointer: pointer,
        kind: PointerDeviceKind.mouse,
        position: tile,
      ),
    );
    await _frames(2);
    binding.handlePointerEvent(
      PointerDownEvent(
        pointer: pointer,
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
        position: tile,
      ),
    );
    if (ahead != null) {
      final strategies = c.read(strategyProvider.notifier);
      unawaited(strategies.openLocal(ahead.id,
          asked: strategies.askedByTheUserNow()));
    }
    await Future<void>.delayed(const Duration(milliseconds: 60));
    frameNumber = null;
    submittedAt = null;
    clock
      ..reset()
      ..start();
    watching = true;
    binding.handlePointerEvent(
      PointerUpEvent(
        pointer: pointer,
        kind: PointerDeviceKind.mouse,
        position: tile,
      ),
    );
    try {
      await _waitFor(() => submittedAt != null, 30);
      await _waitFor(() => timings.containsKey(frameNumber), 5);
    } finally {
      watching = false;
    }
    final frame = timings[frameNumber]!;
    final raster = frame.timestampInMicroseconds(ui.FramePhase.rasterFinish) -
        frame.timestampInMicroseconds(ui.FramePhase.buildFinish);
    built.add(submittedAt!);
    painted.add(submittedAt! + raster);
    _log(
      'OPENFRAME run $run, $label: built ${ms(submittedAt!)} ms, painted '
      '${ms(submittedAt! + raster)} ms after the pointer-up '
      '(that frame rasterised in ${ms(raster)} ms)'
      '${ahead == null ? '' : ', an open of ${ahead.pages.length} pages and ${_itemsIn(ahead)} items started at the press'}',
    );
    await _seconds(1);
  }
  SchedulerBinding.instance.removeTimingsCallback(heard);
  String spread(List<int> values) {
    final sorted = [...values]..sort();
    return 'median ${ms(sorted[sorted.length ~/ 2])} ms, '
        'worst ${ms(sorted.last)} ms';
  }

  _log(
    'OPENFRAME summary, $label, '
    '$runs runs: painted ${spread(painted)}; built ${spread(built)}',
  );
}

void _typeInto(String text) {
  EditableTextState? field;
  void visit(Element element) {
    if (element case StatefulElement(:final EditableTextState state)) {
      field = state;
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  field!.userUpdateTextEditingValue(
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    ),
    SelectionChangedCause.keyboard,
  );
}

EditableTextState _focusedField() {
  EditableTextState? focused;
  void visit(Element element) {
    if (element case StatefulElement(:final EditableTextState state)
        when state.widget.focusNode.hasFocus) {
      focused = state;
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  return focused ?? (throw StateError('no text field has focus'));
}

Future<void> _frames([int count = 3]) async {
  for (var i = 0; i < count; i++) {
    SchedulerBinding.instance.scheduleFrame();
    await SchedulerBinding.instance.endOfFrame;
  }
}

Future<void> _waitFor(bool Function() condition, num seconds) async {
  final deadline = DateTime.now().add(
    Duration(milliseconds: (seconds * 1000).round()),
  );
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('waited $seconds s');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

Future<void> _seconds(num seconds) =>
    Future<void>.delayed(Duration(milliseconds: (seconds * 1000).round()));

double _radians(Object? degrees) =>
    degrees == null ? 0 : (degrees as num) * math.pi / 180;

Offset _point(Map<String, dynamic> step, String key, [int at = 0]) {
  final xy = (step[key] as List).cast<num>();
  return Offset(xy[at].toDouble(), xy[at + 1].toDouble());
}

String? _textOf(Widget widget) => switch (widget) {
      Text(:final data?) => data,
      Text(:final textSpan?) => textSpan.toPlainText(),
      RichText(:final text) => text.toPlainText(),
      _ => null,
    };

bool _isText(Widget widget, String text) =>
    (widget is Text &&
        (widget.data ?? widget.textSpan?.toPlainText()) == text) ||
    (widget is RichText && widget.text.toPlainText() == text);

bool _hasKey(Widget widget, String key) => widget.key == ValueKey<String>(key);

Offset _leftEdgeOfKey(String key) {
  RenderBox? found;
  void visit(Element element) {
    if (found == null && _hasKey(element.widget, key)) {
      if (element.findRenderObject() case final RenderBox box
          when box.attached && box.hasSize) {
        found = box;
        return;
      }
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  final box = found;
  if (box == null) throw StateError('no widget keyed "$key"');
  return box.localToGlobal(Offset(12, box.size.height / 2));
}

int _countOf(bool Function(Widget) test) {
  var count = 0;
  void visit(Element element) {
    if (test(element.widget)) {
      final box = element.findRenderObject();
      if (box is RenderBox && box.hasSize && box.attached) count++;
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement!.visitChildElements(visit);
  return count;
}

Offset _nearest(List<Offset> points, Offset to) {
  if (points.isEmpty) throw StateError('found 0');
  return points.reduce(
    (a, b) => (a - to).distanceSquared <= (b - to).distanceSquared ? a : b,
  );
}

Offset _centerOf(bool Function(Widget) test, {int nth = 0}) {
  final found = <Offset>[];
  void visit(Element element) {
    if (test(element.widget)) {
      final box = element.findRenderObject();
      if (box is RenderBox && box.hasSize && box.attached) {
        found.add(box.localToGlobal(box.size.center(Offset.zero)));
      }
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  if (found.length <= nth) throw StateError('found ${found.length}');
  return found[nth];
}

/// Where a longer text draws [words]: the middle of their first line, in
/// the [nth] text that holds them.
Offset _wordsPoint(String words, {int nth = 0, bool clickable = false}) {
  final found = <Offset>[];
  var covered = <Offset>[];
  void visit(RenderObject node) {
    if (node is RenderParagraph && node.attached && node.hasSize) {
      final at = node.text.toPlainText().indexOf(words);
      final boxes = at < 0
          ? const <ui.TextBox>[]
          : node.getBoxesForSelection(
              TextSelection(baseOffset: at, extentOffset: at + words.length),
            );
      if (boxes.isNotEmpty) {
        final at = node.localToGlobal(boxes.first.toRect().center);
        if (!clickable || insideTheWindow(at)) {
          found.add(at);
        } else {
          covered = [...covered, at];
        }
      }
    }
    node.visitChildren(visit);
  }

  RendererBinding.instance.renderViews.forEach(visit);
  if (found.length <= nth) {
    if (covered.isNotEmpty) {
      throw StateError('"$words" drawn ${found.length + covered.length} times, '
          '${found.length} inside the window, asked for the ${ordinal(nth + 1)}; '
          'the first outside it: ${whyNotTapped(covered.first)}');
    }
    throw StateError(
        '"$words" drawn ${found.length} times, asked for the ${ordinal(nth + 1)}');
  }
  return found[nth];
}

bool _editing() {
  var editing = false;
  void visit(Element element) {
    if (element case StatefulElement(:final EditableTextState state)) {
      editing = editing || state.widget.focusNode.hasFocus;
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  return editing;
}

/// The middle of item [id] as drawn: its innermost outline.
Offset _itemCenter(String id) {
  RenderEditorItemOutline? best;
  var bestDepth = -1;
  void walk(RenderObject node, int depth) {
    if (node is RenderEditorItemOutline && depth > bestDepth) {
      best = node;
      bestDepth = depth;
    }
    node.visitChildren((child) => walk(child, depth + 1));
  }

  void visit(Element element) {
    if (element.widget.key == ValueKey('entity-$id')) {
      final box = element.findRenderObject();
      if (box != null) walk(box, 0);
      return;
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  final outline = best;
  if (outline == null) throw StateError('no outline for $id');
  return outline.localToGlobal(outline.size.center(Offset.zero));
}

Offset _doorPoint(String id) {
  final door = mapDoors.firstWhere((door) => door.id == id);
  // The bar's layer fills the canvas, so its middle is the canvas's.
  final canvasMiddle = _centerOf((w) => _hasKey(w, 'map-door-$id'));
  final canvas = CoordinateSystem.instance.effectiveSize;
  final onCanvas = mapDoorMiddleOnCanvas(
    door,
    isAttack: appProviderContainer.read(mapProvider).isAttack,
  );
  return canvasMiddle - canvas.center(Offset.zero) + onCanvas;
}

var _pointer = 900;
final _pointerClock = Stopwatch()..start();

Future<void> _wheel(Offset at, double dy) async {
  GestureBinding.instance.handlePointerEvent(
    PointerScrollEvent(
      kind: PointerDeviceKind.mouse,
      position: at,
      scrollDelta: Offset(0, dy),
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 300));
  await _frames();
}

Offset? _mouseAt;

/// Puts the mouse at [at]. MouseTracker asserts in debug builds when the
/// same device is added twice, so the mouse leaves first.
void _addMouse(int pointer, Offset at) {
  final binding = GestureBinding.instance;
  final previous = _mouseAt;
  if (previous != null) {
    binding.handlePointerEvent(
      PointerRemovedEvent(kind: PointerDeviceKind.mouse, position: previous),
    );
  }
  _mouseAt = at;
  binding.handlePointerEvent(
    PointerAddedEvent(
      pointer: pointer,
      kind: PointerDeviceKind.mouse,
      position: at,
    ),
  );
}

/// A trackpad swipe: pan-zoom events, one a frame, moving [dy] in all over
/// [over], then the fingers lift, so the list flings the way it does under a
/// real swipe. Waits for the fling to settle.
Future<void> _panScroll(Offset at, double dy, Duration over) async {
  final pointer = _pointer++;
  final binding = GestureBinding.instance;
  // The velocity tracker reads the events' time stamps; without them the
  // swipe has no speed and the list doesn't fling when the fingers lift.
  final clock = Stopwatch()..start();
  Duration now() => _pointerClock.elapsed;
  binding.handlePointerEvent(
    PointerPanZoomStartEvent(
      timeStamp: now(),
      pointer: pointer,
      device: pointer,
      position: at,
    ),
  );
  var pan = Offset.zero;
  while (clock.elapsed < over) {
    await _frames(1);
    final share = clock.elapsed.inMicroseconds / over.inMicroseconds;
    final next = Offset(0, dy * share.clamp(0.0, 1.0));
    binding.handlePointerEvent(
      PointerPanZoomUpdateEvent(
        timeStamp: now(),
        pointer: pointer,
        device: pointer,
        position: at,
        pan: next,
        panDelta: next - pan,
      ),
    );
    pan = next;
  }
  binding.handlePointerEvent(
    PointerPanZoomEndEvent(
      timeStamp: now(),
      pointer: pointer,
      device: pointer,
      position: at,
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 1500));
  await _frames();
}

Future<void> _hover(Offset at) async {
  final pointer = _pointer++;
  _addMouse(pointer, at);
  GestureBinding.instance.handlePointerEvent(
    PointerHoverEvent(
      pointer: pointer,
      kind: PointerDeviceKind.mouse,
      position: at,
    ),
  );
  await _frames();
}

/// Clicks at [at], [times] in a row as a double-click does, or taps there
/// with a finger when [touch].
Future<void> _tap(
  Offset at, {
  bool secondary = false,
  Duration hold = const Duration(milliseconds: 60),
  int times = 1,
  bool touch = false,
  String? markAtRelease,
}) async {
  final pointer = _pointer++;
  final binding = GestureBinding.instance;
  final kind = touch ? PointerDeviceKind.touch : PointerDeviceKind.mouse;
  if (!touch) {
    _addMouse(pointer, at);
    binding.handlePointerEvent(
      PointerHoverEvent(pointer: pointer, kind: kind, position: at),
    );
    await _frames(2);
  }
  for (var i = 0; i < times; i++) {
    if (i > 0) await Future<void>.delayed(const Duration(milliseconds: 80));
    binding.handlePointerEvent(
      PointerDownEvent(
        pointer: pointer,
        kind: kind,
        buttons: secondary ? kSecondaryMouseButton : kPrimaryMouseButton,
        position: at,
      ),
    );
    await Future<void>.delayed(hold);
    if (markAtRelease != null) _marks[markAtRelease] = Stopwatch()..start();
    binding.handlePointerEvent(
      PointerUpEvent(pointer: pointer, kind: kind, position: at),
    );
  }
  await Future<void>.delayed(const Duration(milliseconds: 500));
  await _frames();
}

void _click(Offset at) {
  final pointer = _pointer++;
  final binding = GestureBinding.instance;
  _addMouse(pointer, at);
  binding.handlePointerEvent(PointerHoverEvent(
    pointer: pointer,
    kind: PointerDeviceKind.mouse,
    position: at,
  ));
  binding.handlePointerEvent(PointerDownEvent(
    pointer: pointer,
    kind: PointerDeviceKind.mouse,
    buttons: kPrimaryMouseButton,
    position: at,
  ));
  binding.handlePointerEvent(PointerUpEvent(
    pointer: pointer,
    kind: PointerDeviceKind.mouse,
    position: at,
  ));
}

Future<void> _raceLeave(Map<String, dynamic> step) async {
  final c = appProviderContainer;
  final openedName = step['raceLeave'] as String;
  final leftName = step['from'] as String;
  final pageName = step['page'] as String;
  final runs = (step['runs'] ?? 50) as int;
  final pictures = (step['unusedPictures'] ?? 20) as int;
  final undoes = step['second'] == 'undo';
  StrategyData named(String name) => const LocalLibrary()
      .storedStrategies
      .firstWhere((strategy) => strategy.name == name);
  final left = named(leftName);
  final opened = named(openedName);
  final firstPageId = ([...left.pages]
        ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex)))
      .first
      .id;
  List<String> agentsOnFirstPage() => [
        for (final agent in const LocalLibrary()
            .storedStrategy(left.id)!
            .pages
            .firstWhere((page) => page.id == firstPageId)
            .agentData)
          agent.id,
      ];
  String ms(int micros) => (micros / 1000).toStringAsFixed(1);
  var emptied = 0;
  var editsTaken = 0;
  var openedUnsaved = 0;
  var pressedDuring = 0;
  final windows = <int>[];
  final leftAgents = <String>{};
  var mixedFrames = 0;
  var framesWatched = 0;
  var watching = false;
  SchedulerBinding.instance.addPersistentFrameCallback((_) {
    if (!watching) return;
    framesWatched++;
    if (c.read(strategyProvider).strategyId == opened.id &&
        c.read(agentProvider).any((agent) => leftAgents.contains(agent.id))) {
      mixedFrames++;
    }
  });
  for (var run = 1; run <= runs; run++) {
    final original =
        cloneStrategy(const LocalLibrary().storedStrategy(left.id)!);
    final strategies = c.read(strategyProvider.notifier);
    switch (await strategies.openLocal(left.id,
        asked: strategies.askedByTheUserNow())) {
      case Changed():
        break;
      case GaveWay() || Missing():
        throw StateError('$leftName did not open');
    }
    await _frames();
    if (undoes) {
      final moved = c.read(agentProvider).first;
      c
          .read(agentProvider.notifier)
          .updatePosition(moved.position + const Offset(30, 0), moved.id);
      await c.read(strategyProvider.notifier).forceSaveNow(left.id);
      await _frames();
    }
    final before = agentsOnFirstPage();
    leftAgents
      ..clear()
      ..addAll([for (final agent in c.read(agentProvider)) agent.id]);
    final root = await strategyFoldersRoot();
    final images = Directory(
      path.join(strategyFolderPath(root.path, opened.id), 'images'),
    )..createSync(recursive: true);
    for (var i = 0; i < pictures; i++) {
      File(path.join(images.path, 'race-unused-$run-$i.png'))
          .writeAsBytesSync(List.filled(16384, run % 251));
    }
    final page = clickableCenterOf(
      note: _log,
      (w) => _isText(w, pageName),
      what: 'the page "$pageName"',
    );
    final switcher = _point(step, 'switcherAt');
    await _tap(switcher);
    final item = _nearest(
      clickableCentersOf((w) => _isText(w, openedName)),
      switcher,
    );
    final clock = Stopwatch();
    int? cleared;
    int? openedAt;
    int? secondClick;
    var taken = false;
    final subscriptions = [
      c.listen(agentProvider, (_, next) {
        if (next.isEmpty && cleared == null)
          cleared = clock.elapsedMicroseconds;
        if (next.isNotEmpty && c.read(strategyProvider).strategyId == left.id) {
          taken = true;
        }
      }),
      c.listen(strategyProvider.select((state) => state.strategyId), (_, next) {
        if (next == opened.id) openedAt ??= clock.elapsedMicroseconds;
      }),
    ];
    clock.start();
    watching = true;
    _click(item);
    SchedulerBinding.instance.scheduleFrame();
    await SchedulerBinding.instance.endOfFrame;
    secondClick = clock.elapsedMicroseconds;
    if (undoes) {
      _press(['controlLeft', 'keyZ']);
    } else {
      _click(page);
    }
    final settleBy = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(settleBy) &&
        !(c.read(strategyProvider).strategyId == opened.id &&
            !c.read(strategyPageSessionProvider).isApplyingPage)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await Future<void>.delayed(const Duration(seconds: 1));
    watching = false;
    final endedOn = c.read(strategyProvider).strategyId == opened.id
        ? openedName
        : c.read(strategyProvider).strategyName;
    final session = c.read(strategyPageSessionProvider);
    final unsaved = !c.read(strategyProvider).isSaved;
    if (taken) editsTaken++;
    if (unsaved) openedUnsaved++;
    final during = openedAt != null && secondClick < openedAt!;
    if (undoes && during) pressedDuring++;
    await _frames();
    for (final subscription in subscriptions) {
      subscription.close();
    }
    final after = agentsOnFirstPage();
    final lost = before.isNotEmpty && after.isEmpty;
    if (lost) emptied++;
    if (undoes || !listEquals(before, after)) {
      (await const LocalLibrary().savePageOnScreen(original)).orThrow();
    }
    final window = switch ((cleared, openedAt)) {
      (final from?, final to?) => to - from,
      _ => null,
    };
    if (window != null) windows.add(window);
    _log(
        'RACE run $run: ${lost ? 'the left page was saved empty' : 'the left page kept its ${before.length} agents'}; '
        'canvas cleared ${cleared == null ? 'never' : '${ms(cleared!)} ms'} after the first click, '
        'second click ${ms(secondClick)} ms after it, '
        '$openedName published ${openedAt == null ? 'never' : '${ms(openedAt!)} ms'} after it; '
        'window ${window == null ? 'not measured' : '${ms(window)} ms'}; '
        'ended on $endedOn page ${session.activePageId}'
        '${session.isApplyingPage ? ' still applying' : ''}'
        '${undoes ? '; the undo, pressed ${during ? 'before' : 'after'} $openedName opened, was ${taken ? 'taken' : 'not taken'}, $endedOn ${unsaved ? 'marked unsaved' : 'saved'}' : ''}');
  }
  windows.sort();
  _log('RACE summary: $runs runs, the left page saved empty $emptied times; '
      'window median ${windows.isEmpty ? '-' : ms(windows[windows.length ~/ 2])} ms, '
      'worst ${windows.isEmpty ? '-' : ms(windows.last)} ms; '
      '$mixedFrames of $framesWatched frames drawn showed the left '
      'strategy\'s agents with the other strategy open'
      '${undoes ? '; the undo pressed during the open $pressedDuring of $runs runs, taken during the open $editsTaken times, the strategy opened marked unsaved $openedUnsaved times' : ''}');
  if (undoes && step.containsKey('expectTaken') && pressedDuring == 0) {
    _failedSteps++;
    _log('FAIL raceLeave: no run pressed Ctrl+Z while the open ran, so '
        'nothing was tested');
  }
  if (step['expectTaken'] case final int expected when expected != editsTaken) {
    _failedSteps++;
    _log('FAIL raceLeave: the undo was taken during the open $editsTaken '
        'times, expected $expected');
  }
  if (step['expectEmptied'] case final int expected when expected != emptied) {
    _failedSteps++;
    _log('FAIL raceLeave: the left page was saved empty $emptied times, '
        'expected $expected');
  }
}

Future<void> _drag(
  List<Offset> points, {
  int stepsPerLeg = 30,
  String? shotWhileHeld,
  String? markAtRelease,
  Map<int, List<Map<String, Object?>>> stepsAt = const {},
}) async {
  final pointer = _pointer++;
  final binding = GestureBinding.instance;
  _addMouse(pointer, points.first);
  binding.handlePointerEvent(
    PointerHoverEvent(
      pointer: pointer,
      kind: PointerDeviceKind.mouse,
      position: points.first,
    ),
  );
  await _frames(2);
  binding.handlePointerEvent(
    PointerDownEvent(
      pointer: pointer,
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
      position: points.first,
    ),
  );
  var last = points.first;
  try {
    await _frames(2);
    for (final held in stepsAt[0] ?? const []) {
      await _run(held);
    }
    for (final (leg, to) in points.skip(1).indexed) {
      final from = last;
      for (var i = 1; i <= stepsPerLeg; i++) {
        final at = from + (to - from) * (i / stepsPerLeg);
        binding.handlePointerEvent(
          PointerMoveEvent(
            pointer: pointer,
            kind: PointerDeviceKind.mouse,
            buttons: kPrimaryMouseButton,
            position: at,
            delta: at - last,
          ),
        );
        last = at;
        await _frames(1);
      }
      for (final held in stepsAt[leg + 1] ?? const []) {
        await _run(held);
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (shotWhileHeld != null) await _run({'shot': shotWhileHeld});
    if (markAtRelease != null) _marks[markAtRelease] = Stopwatch()..start();
  } finally {
    binding.handlePointerEvent(
      PointerUpEvent(
        pointer: pointer,
        kind: PointerDeviceKind.mouse,
        position: last,
      ),
    );
  }
  await Future<void>.delayed(const Duration(milliseconds: 300));
  await _frames();
}

const _keys = {
  'digit0': (LogicalKeyboardKey.digit0, PhysicalKeyboardKey.digit0, '0'),
  'digit1': (LogicalKeyboardKey.digit1, PhysicalKeyboardKey.digit1, '1'),
  'digit2': (LogicalKeyboardKey.digit2, PhysicalKeyboardKey.digit2, '2'),
  'digit3': (LogicalKeyboardKey.digit3, PhysicalKeyboardKey.digit3, '3'),
  'keyA': (LogicalKeyboardKey.keyA, PhysicalKeyboardKey.keyA, 'a'),
  'keyC': (LogicalKeyboardKey.keyC, PhysicalKeyboardKey.keyC, 'c'),
  'keyD': (LogicalKeyboardKey.keyD, PhysicalKeyboardKey.keyD, 'd'),
  'keyE': (LogicalKeyboardKey.keyE, PhysicalKeyboardKey.keyE, 'e'),
  'keyF': (LogicalKeyboardKey.keyF, PhysicalKeyboardKey.keyF, 'f'),
  'keyQ': (LogicalKeyboardKey.keyQ, PhysicalKeyboardKey.keyQ, 'q'),
  'keyS': (LogicalKeyboardKey.keyS, PhysicalKeyboardKey.keyS, 's'),
  'keyV': (LogicalKeyboardKey.keyV, PhysicalKeyboardKey.keyV, 'v'),
  'keyZ': (LogicalKeyboardKey.keyZ, PhysicalKeyboardKey.keyZ, 'z'),
  'controlLeft': (
    LogicalKeyboardKey.controlLeft,
    PhysicalKeyboardKey.controlLeft,
    null,
  ),
  'shiftLeft': (
    LogicalKeyboardKey.shiftLeft,
    PhysicalKeyboardKey.shiftLeft,
    null,
  ),
  'altLeft': (
    LogicalKeyboardKey.altLeft,
    PhysicalKeyboardKey.altLeft,
    null,
  ),
  'space': (LogicalKeyboardKey.space, PhysicalKeyboardKey.space, ' '),
  'escape': (LogicalKeyboardKey.escape, PhysicalKeyboardKey.escape, null),
  'delete': (LogicalKeyboardKey.delete, PhysicalKeyboardKey.delete, null),
  'arrowLeft': (
    LogicalKeyboardKey.arrowLeft,
    PhysicalKeyboardKey.arrowLeft,
    null,
  ),
  'arrowRight': (
    LogicalKeyboardKey.arrowRight,
    PhysicalKeyboardKey.arrowRight,
    null,
  ),
};

var _keyTime = 0;

/// Presses [names] in order and lets go in reverse, as hands do.
/// Keeps other windows from changing what the script is testing. When one
/// takes the foreground, Flutter parks keyboard focus at the root of the focus
/// tree: a text field blurs and a driver key reaches no widget. On a desktop
/// shared with other driver runs that happens all the time, so a driver run
/// ignores OS focus. It needs none: its input is sent inside the process.
void _ignoreOsFocus() {
  final binding = WidgetsBinding.instance;
  binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  binding.platformDispatcher.onViewFocusChange = (_) {};
  SystemChannels.lifecycle.setMessageHandler((_) async => null);
}

/// Fails a key step that would reach no widget, instead of logging ok.
Future<void> _expectKeyFocus() async {
  try {
    await _waitFor(
      () => FocusManager.instance.primaryFocus?.context != null,
      2,
    );
  } on TimeoutException {
    throw StateError(
      'no keyboard focus for this key: ${FocusManager.instance.primaryFocus}',
    );
  }
}

void _press(List<String> names) {
  _sendKeys([
    for (final name in names) _keyDown(name),
    for (final name in names.reversed) _keyUp(name),
  ]);
}

KeyEvent _keyDown(String name) => KeyDownEvent(
      physicalKey: _keys[name]!.$2,
      logicalKey: _keys[name]!.$1,
      character: _keys[name]!.$3,
      timeStamp: Duration(milliseconds: _keyTime += 20),
    );

KeyEvent _keyUp(String name) => KeyUpEvent(
      physicalKey: _keys[name]!.$2,
      logicalKey: _keys[name]!.$1,
      timeStamp: Duration(milliseconds: _keyTime += 20),
    );

void _sendKeys(List<KeyEvent> events) {
  for (final event in events) {
    HardwareKeyboard.instance.handleKeyEvent(event);
    // The app's shortcuts still listen here; the engine sends both.
    // ignore: deprecated_member_use
    ServicesBinding.instance.keyEventManager.keyMessageHandler?.call(
      // ignore: deprecated_member_use
      KeyMessage([event], null),
    );
  }
}

const _icons = {
  'x': LucideIcons.x,
  'house300': LucideIcons.house300,
  'chevronLeft300': LucideIcons.chevronLeft300,
  'chevronDown': LucideIcons.chevronDown,
  'pencil': LucideIcons.pencil,
  'eye': LucideIcons.eye,
  'radar': LucideIcons.radar,
  'square': LucideIcons.square,
  'type': LucideIcons.type,
  'camera': LucideIcons.camera,
  'settings200': LucideIcons.settings200,
  'play': LucideIcons.play,
  'pause': LucideIcons.pause,
  'image': LucideIcons.image,
  'clipboard': LucideIcons.clipboard,
  'plus': LucideIcons.plus,
  'archiveRestore': LucideIcons.archiveRestore,
};

// Stands in for the OS save dialog: answers with dir/fileName, or dir/typedName
// as a user who renamed the file would, and writes the bytes when given, as
// FilePicker does on desktop.
class _FakeSaver extends FilePicker {
  _FakeSaver(this.dir, this.typedName);
  final String dir;
  final String? typedName;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    await Directory(dir).create(recursive: true);
    final path = '$dir${Platform.pathSeparator}${typedName ?? fileName}';
    if (bytes != null) await File(path).writeAsBytes(bytes);
    _log('SAVE $path bytes=${bytes?.length}');
    return path;
  }

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async {
    await Directory(dir).create(recursive: true);
    return dir;
  }
}

class _FakeOpener extends FilePicker {
  _FakeOpener(this.filePath);
  final String filePath;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    final file = File(filePath);
    _log('PICK $filePath');
    return FilePickerResult([
      PlatformFile(
        path: filePath,
        name: file.uri.pathSegments.last,
        size: file.lengthSync(),
      ),
    ]);
  }
}

/// The links opened, kept here so a run never opens a browser on the desktop
/// it shares.
final _openedLinks = <String>[];

class _RecordingUrlLauncher extends UrlLauncherPlatform {
  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    _openedLinks.add(url);
    return true;
  }

  @override
  Future<bool> launch(
    String url, {
    required bool useSafariVC,
    required bool useWebView,
    required bool enableJavaScript,
    required bool enableDomStorage,
    required bool universalLinksOnly,
    required Map<String, String> headers,
    String? webOnlyWindowName,
  }) async {
    _openedLinks.add(url);
    return true;
  }
}

/// Every item on the open page that takes a caption.
List<PlacedWidget> _placedItems() {
  final c = appProviderContainer;
  return [
    ...c.read(agentProvider),
    ...c.read(abilityProvider),
    ...c.read(textProvider),
    ...c.read(placedImageProvider).images,
    ...c.read(utilityProvider),
  ];
}

bool _settled() {
  final c = appProviderContainer;
  return c.read(strategyOpQueueProvider).pending.isEmpty &&
      c.read(cloudMediaUploadQueueProvider).jobs.isEmpty &&
      c.read(cloudSyncStatusProvider) == CloudSyncStatus.synced;
}

String? _notStill() {
  final c = appProviderContainer;
  final scheduler = SchedulerBinding.instance;
  if (c.read(strategyOpeningProvider) case final opening?) {
    return 'strategy ${opening.strategyId} is still opening';
  }
  final phase = c.read(transitionProvider).phase;
  if (phase != PageTransitionPhase.idle) {
    return 'the page transition is ${phase.name}';
  }
  if (c.read(strategyPageSessionProvider).isApplyingPage) {
    return 'a page is still being applied';
  }
  if (scheduler.transientCallbackCount > 0) {
    return '${scheduler.transientCallbackCount} animations are running';
  }
  if (scheduler.hasScheduledFrame) return 'a frame is waiting to be drawn';
  return null;
}

String? _appNotReady() {
  if (appProviderContainer.read(launchIntroProvider)?.intro ==
      LaunchIntro.splash) {
    return 'the splash is still playing';
  }
  if (_countOf((widget) => widget is FolderNavigator) == 0) {
    return 'the library is not on screen';
  }
  return _notStill();
}

String? _editorNotReady(String? name) {
  final c = appProviderContainer;
  final strategy = c.read(strategyProvider);
  final id = strategy.strategyId;
  if (id == null) return 'no strategy is open';
  if (name != null && strategy.strategyName != name) {
    return '"${strategy.strategyName}" is open, not "$name"';
  }
  final route = mouseNavigationRouteObserver.editorRoute;
  if (route is! ModalRoute || route.animation?.isCompleted != true) {
    return 'the editor is not on screen';
  }
  if (c.read(strategyOpeningProvider) != null) return 'the open is running';
  final page = c.read(strategyPageSessionProvider).activePageId;
  if (page == null) return 'no page is shown';
  if (!c.read(canvasShowsProvider.notifier).shows(id, page)) {
    return 'the canvas does not show page $page yet';
  }
  if (c.read(storePageNotReadProvider) case final notRead?) {
    return 'the store has not read page ${notRead.pagePublicId}';
  }
  if (!c.read(currentStrategyCapabilitiesProvider).canEditPages) {
    return 'page $page cannot be edited';
  }
  return _notStill();
}

Future<void> _waitUntilReady(String? Function() notReady, num seconds) async {
  final deadline = DateTime.now().add(
    Duration(milliseconds: (seconds * 1000).round()),
  );
  Duration? readyAtFrame;
  while (true) {
    final why = notReady();
    final frame = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    if (why == null && readyAtFrame == frame) return;
    readyAtFrame = why == null ? frame : null;
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('not ready after $seconds s: ${why ?? 'a frame was '
          'drawn between two looks'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

String _pageItems(ProviderContainer c) => jsonEncode([
      AgentProvider.objectToJson(c.read(agentProvider)),
      AbilityProvider.objectToJson(c.read(abilityProvider)),
      UtilityProvider.objectToJson(c.read(utilityProvider)),
      TextProvider.objectToJson(c.read(textProvider)),
      DrawingProvider.objectToJson(c.read(drawingProvider).elements),
      [for (final image in c.read(placedImageProvider).images) image.toJson()],
      LineUpProvider.objectToJson(c.read(lineUpProvider).graph),
    ]);

String _probe() {
  final c = appProviderContainer;
  final snapshot = c.read(remoteEditorSnapshotProvider).valueOrNull;
  final queue = c.read(strategyOpQueueProvider);
  return jsonEncode({
    'strategy': c.read(strategyProvider).strategyName,
    'remoteElements':
        snapshot?.activePage?.elements.where((e) => !e.deleted).length,
    'remoteLineups':
        snapshot?.activePage?.lineups.where((e) => !e.deleted).length,
    'queuedOps': queue.pending.length,
    'attention': queue.attentionByEntityKey.length,
    'queueError': '${queue.lastError}',
    'mediaJobs': [
      for (final job in c.read(cloudMediaUploadQueueProvider).jobs)
        '${job.assetPublicId}:${_jobPhase(job)}',
    ],
    'syncStatus': c.read(cloudSyncStatusProvider).name,
    'unsaved': c.read(strategySaveStateProvider).isDirty,
    'canLeave': c.read(strategySaveStateProvider).canLeaveSafely,
    'deletedPage': c.read(strategyPageSessionProvider).deletedPage?.name,
    'page': c.read(strategyPageSessionProvider).activePageId,
    'canvasHeld': c.read(strategySaveStateProvider.notifier).canvasHeld,
    'agentsOnPageInHive': _agentsOnPageInHive(c),
  });
}

int? _agentsOnPageInHive(ProviderContainer c) {
  final id = c.read(strategyProvider).strategyId;
  final pageId = c.read(strategyPageSessionProvider).activePageId;
  if (id == null || pageId == null) return null;
  final stored = const LocalLibrary().storedStrategy(id);
  return stored?.pages
      .where((page) => page.id == pageId)
      .firstOrNull
      ?.agentData
      .length;
}

/// Puts a just-added item, which starts at (500, 500), so that its middle is
/// drawn at [target] on screen.
Future<void> _place(
  String id,
  Offset target,
  void Function(Offset) moveTo,
) async {
  await Future<void>.delayed(const Duration(milliseconds: 300));
  await _frames();
  final at = _itemCenter(id);
  final coordinates = CoordinateSystem.instance;
  final zoom = appProviderContainer.read(screenZoomProvider);
  final onScreen = (coordinates.screenToCoordinate(target) -
          coordinates.screenToCoordinate(at)) /
      zoom;
  // Defense draws the attack-side world turned half a circle.
  final delta =
      appProviderContainer.read(mapProvider).isAttack ? onScreen : -onScreen;
  moveTo(const Offset(500, 500) + delta);
  await Future<void>.delayed(const Duration(milliseconds: 300));
  await _frames();
}

Future<List<String>> _storeLines(Future<List<String>> lines) async {
  try {
    return await lines;
  } on StoreStepFailed catch (failed) {
    failed.problems.forEach(_log);
    throw StateError('the library store step failed');
  }
}

Future<void> _waitUntil(Future<bool> Function() condition, num seconds) async {
  final deadline = DateTime.now().add(
    Duration(milliseconds: (seconds * 1000).round()),
  );
  while (!await condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('waited $seconds s');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

Future<void> _run(Map<String, dynamic> step) async {
  final c = appProviderContainer;
  final name = step.keys.first;
  final value = step[name];
  final nth = (step['nth'] ?? 0) as int;
  if (!DriveHost.desktop && desktopOnlySteps.contains(name)) {
    throw StateError('$name runs only on desktop');
  }
  switch (name) {
    case 'wait':
      await _seconds(value as num);
    case 'watchLibraryText':
      _pictureWatches.add(
        _watchLibraryText(
          value as String,
          gone: step['gone'] == true,
          mark: step['since'] as String,
          seconds: (step['seconds'] ?? 10) as num,
        ),
      );
    case 'expectMigration':
      final expected = {...?(value as Map<String, dynamic>?)};
      bool matches() {
        try {
          migrationLines(c, expected: expected);
          return true;
        } on StoreStepFailed {
          return false;
        }
      }

      final until = DateTime.now().add(
        Duration(
            milliseconds: (((step['seconds'] ?? 0) as num) * 1000).round()),
      );
      while (!matches() && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      (await _storeLines(
        Future.sync(() => migrationLines(c, expected: expected)),
      ))
          .forEach(_log);
    case 'storeDoubtCommitOf':
      SlowedEngine.doubtCommitOf = value as String;
      SlowedEngine.doubtedACommit = false;
      _cloudStore.stopArmed = true;
      _log('STORE the next commit that lands holding "$value" answers that '
          'it may not have');
    case 'storeRefuseNextOpen':
      SlowedEngine.refuseNextLease = true;
      _log('STORE the next open of the store is refused');
    case 'expectStoreStopped':
      final wanted = value as bool;
      bool stopped() => c.read(libraryStoreStoppedProvider) != null;
      try {
        await _waitFor(
          () => stopped() == wanted,
          (step['seconds'] ?? 0) as num,
        );
      } on TimeoutException {
        throw StateError(
          'saving is ${stopped() ? 'stopped' : 'not stopped'}: the store is '
          '${c.read(libraryStoreProvider).runtimeType}',
        );
      }
      if (!wanted) _cloudStore.stopArmed = false;
      _log(
          'STORESTOPPED $wanted (${c.read(libraryStoreProvider).runtimeType})');
    case 'expectLocalInStore':
      final named = value as String;
      final held = switch (c.read(libraryStoreProvider)) {
        LibraryStoreReady(
          store: LibraryStore(library: LibraryOpen(:final list))
        ) =>
          list.strategies
              .where((summary) =>
                  summary.name == named && summary.sync is KeptHere)
              .length,
        final other =>
          throw StateError('the store is not open: ${other.runtimeType}'),
      };
      if (held != 1) {
        throw StateError(
            'the open store holds $held local strategies named "$named"');
      }
      _log('STORELOCAL "$named" is in the open store once');
    case 'recoverStops':
      _cloudStore.recoversStops = true;
      _recoverStops(c);
      _log('STORE a stop is recovered by pressing Try again, as a player '
          'would');
    case 'storeTryAgain':
      await c.read(tryStoreAgainProvider)();
      _log('STORE tried again: ${c.read(libraryStoreProvider).runtimeType}');
    case 'slowStoreCommits':
      SlowedEngine.commitDelay = Duration(milliseconds: (value as num).round());
      _log(
          'STORE commits now wait ${SlowedEngine.commitDelay.inMilliseconds} ms');
    case 'soak':
      final until = DateTime.now().add(
        Duration(milliseconds: ((value as num) * 1000).round()),
      );
      while (DateTime.now().isBefore(until)) {
        await _checkItems();
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    case 'waitText':
      final gone = step['gone'] == true;
      final containing = step['containing'] == true;
      await _waitFor(() {
        try {
          _centerOf((w) => containing
              ? _textOf(w)?.contains(value as String) ?? false
              : _isText(w, value as String));
          return !gone;
        } on StateError {
          return gone;
        }
      }, (step['seconds'] ?? 120) as num);
    case 'waitSettled':
      // Work that never reaches the server is a failure, whatever else
      // went right.
      try {
        await _waitFor(_settled, value as num);
      } on TimeoutException {
        throw StateError('not settled: ${_probe()}');
      }
    case 'waitAppReady':
      await _waitUntilReady(_appNotReady, value as num);
    case 'waitEditor':
      await _waitUntilReady(
        () => _editorNotReady(value is String ? value : null),
        (step['seconds'] ?? 60) as num,
      );
    case 'waitStill':
      await _waitUntilReady(_notStill, value as num);
    case 'waitFile':
      await _waitUntil(
        () => _host.exists(value as String),
        (step['seconds'] ?? 300) as num,
      );
    case 'signal':
      await _host.signal(value as String);
    case 'waitSignal':
      // Only this run's: a signal file left from another run doesn't count.
      await _waitUntil(
        () => _host.signalled(value as String),
        (step['seconds'] ?? 300) as num,
      );
    case 'tapText':
      await _tap(
        clickableCenterOf(
          note: _log,
          (w) => _isText(w, value as String),
          what: 'tapText "$value"',
          disabled: step['disabled'] == true,
          nth: nth,
        ),
        secondary: step['button'] == 'secondary',
        markAtRelease: step['mark'] as String?,
        touch: step['touch'] == true,
      );
    case 'tapKey':
      await _tap(
        clickableCenterOf(
          note: _log,
          (w) => _hasKey(w, value as String),
          what: 'tapKey "$value"',
          disabled: step['disabled'] == true,
          nth: nth,
        ),
        secondary: step['button'] == 'secondary',
        markAtRelease: step['mark'] as String?,
      );
    case 'tapIcon':
      final icon = _icons[value as String]!;
      await _tap(clickableCenterOf(
        note: _log,
        (w) => w is Icon && w.icon == icon,
        what: 'tapIcon "$value"',
        disabled: step['disabled'] == true,
        nth: nth,
      ));
    case 'tapAt':
      await _tap(
        _point(step, name),
        secondary: step['button'] == 'secondary',
        hold: Duration(
          milliseconds: (((step['hold'] ?? 0.06) as num) * 1000).round(),
        ),
      );
    case 'backButton':
      _pressMouse(_point(step, name), buttons: kBackMouseButton);
      await _frames();
    case 'closeWindow':
      await windowManager.close();
      await _frames();
    case 'openTwice':
      for (final name in (value as List).cast<String>()) {
        final strategy = const LocalLibrary()
            .storedStrategies
            .firstWhere((stored) => stored.name == name);
        switch (StrategyView.open(
          appNavigatorKey.currentState!,
          asked: c.read(strategyProvider.notifier).askedByTheUserNow(),
          initialStrategyId: strategy.id,
          initialStrategyName: strategy.name,
          initialStrategySource: StrategySource.local,
          initialMapValue: strategy.mapData,
        )) {
          case Pushed():
            break;
          case Refused():
            throw StateError('the editor for $name was refused');
        }
      }
      await _frames();
    case 'hoverAt':
      await _hover(_point(step, name));
    case 'tapWords':
      await _tap(
        _wordsPoint(value as String, nth: nth, clickable: true),
        secondary: step['button'] == 'secondary',
        times: (step['times'] ?? 1) as int,
        touch: step['touch'] == true,
      );
    case 'hoverWords':
      await _hover(_wordsPoint(value as String, nth: nth));
    case 'dragKey':
      final from = _leftEdgeOfKey(value as String);
      await _drag([from, from + _point(step, 'by')]);
    case 'dragWords':
      final from = _wordsPoint(value as String, nth: nth, clickable: true);
      await _drag([from, from + _point(step, 'by')]);
    case 'tapDoor':
      await _tap(_doorPoint(value as String));
    case 'hoverDoor':
      await _hover(_doorPoint(value as String));
    case 'dragAt':
      await _drag(
        [_point(step, name), _point(step, name, 2)],
        markAtRelease: step['mark'] as String?,
      );
    case 'path':
      final points = <Offset>[];
      final stepsAt = <int, List<Map<String, Object?>>>{};
      for (final entry in value as List) {
        if (entry case final Map held) {
          (stepsAt[points.length - 1] ??= []).add(held.cast<String, Object?>());
        } else {
          final xy = (entry as List).cast<num>();
          points.add(Offset(xy[0].toDouble(), xy[1].toDouble()));
        }
      }
      await _drag(points,
          stepsPerLeg: 6,
          shotWhileHeld: step['held'] as String?,
          stepsAt: stepsAt);
    case 'scrollAt':
      final xy = (value as List).cast<num>();
      await _wheel(
          Offset(xy[0].toDouble(), xy[1].toDouble()), xy[2].toDouble());
    case 'scrollTo':
      final at = _point(step, 'at');
      final where = '(${at.dx.round()}, ${at.dy.round()})';
      bool tappable() {
        try {
          clickableCenterOf((w) => _isText(w, value as String),
              what: 'scrollTo "$value"');
          return true;
        } on StateError {
          return false;
        }
      }

      var scrolls = 0;
      while (!tappable()) {
        if (scrolls == 60) {
          throw StateError('"$value" could not be tapped after $scrolls '
              'wheel turns at $where');
        }
        await _wheel(at, 200);
        scrolls++;
      }
      _log('SCROLLED $scrolls wheel turns at $where to "$value"');
    case 'panScroll':
      final v = (value as List).cast<num>();
      await _panScroll(
        Offset(v[0].toDouble(), v[1].toDouble()),
        v[2].toDouble(),
        Duration(milliseconds: v[3].toInt()),
      );
    case 'key':
      await _expectKeyFocus();
      if (step['mark'] case final String mark) {
        _marks[mark] = Stopwatch()..start();
      }
      _press([value as String]);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await _frames();
    case 'keyCombo':
      await _expectKeyFocus();
      _press((value as List).cast<String>());
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await _frames();
    case 'holdKey':
      _sendKeys([_keyDown(value as String)]);
      await _frames();
    case 'letGoKey':
      _sendKeys([_keyUp(value as String)]);
      await _frames();
    case 'typeInFocused':
      final text = value as String;
      _focusedField().userUpdateTextEditingValue(
        TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        ),
        SelectionChangedCause.keyboard,
      );
      await _frames();
    case 'submitFocused':
      _focusedField().performAction(TextInputAction.done);
      await _frames();
    case 'typeText':
      _typeInto(value as String);
      await _frames();
    case 'resize':
      final wh = (value as List).cast<num>();
      await windowManager.setSize(Size(wh[0].toDouble(), wh[1].toDouble()));
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await _frames();
    case 'addAgent':
      final id = value as String;
      final agents = c.read(agentProvider.notifier);
      final type = AgentType.values.byName((step['agent'] ?? 'jett') as String);
      final isAlly = step['enemy'] != true;
      final cone = step['cone'] as String?;
      agents.addAgent(
        cone == null
            ? PlacedAgent(
                id: id,
                type: type,
                position: const Offset(500, 500),
                isAlly: isAlly,
              )
            : PlacedViewConeAgent(
                id: id,
                type: type,
                position: const Offset(500, 500),
                presetType: UtilityType.values.byName(cone),
                rotation: _radians(step['facing']),
                length: ((step['length'] ?? 0) as num).toDouble(),
                isAlly: isAlly,
              ),
      );
      if (step.containsKey('at')) {
        await _place(
            id, _point(step, 'at'), (p) => agents.updatePosition(p, id));
      }
    case 'liveHandOffCost':
      final shown =
          c.read(remoteEditorSnapshotProvider).valueOrNull?.activePage;
      final strategy =
          c.read(remoteEditorSnapshotProvider.notifier).activeStrategyPublicId;
      final sender = c.read(cloudSenderProvider);
      if (shown == null || strategy == null || shown.elements.isEmpty) {
        throw StateError('liveHandOffCost needs a cloud page with items open');
      }
      if (sender == null) {
        throw StateError('liveHandOffCost needs --cloud-store send');
      }
      final runs = (value as num).toInt();
      final page = shown.page.publicId;
      const point = ResultPoint(client: 1, connection: 1, snapshot: 1);
      final changed = shown.elements.first;
      final edit = LivePageAnswer(
        RemotePageSnapshot(
          page: shown.page,
          content: shown.content,
          elements: [
            RemoteElement(
              publicId: changed.publicId,
              strategyPublicId: changed.strategyPublicId,
              pagePublicId: changed.pagePublicId,
              elementType: changed.elementType,
              payload: changed.payload,
              sortIndex: changed.sortIndex,
              revision: changed.revision + 1,
              deleted: changed.deleted,
              createdAt: changed.createdAt,
            ),
            ...shown.elements.skip(1),
          ],
          lineups: shown.lineups,
          assetsById: shown.assetsById,
        ),
        pagePublicId: page,
        point: point,
      );
      final first = LivePageAnswer(shown, pagePublicId: page, point: point);
      String ms(num micros) => (micros / 1000).toStringAsFixed(2);
      String median(List<int> each) {
        each.sort();
        return ms((each[(runs - 1) ~/ 2] + each[runs ~/ 2]) / 2);
      }

      final seeding = Stopwatch()..start();
      final heldOnPage = await sender.store.heldOnPage(strategy, page);
      final read = seeding.elapsedMicroseconds;
      final held = DecodedRows.of(heldOnPage);
      seeding.stop();
      _log(
        'HANDOFF seeding a watch\'s index once, ${shown.elements.length} '
        'items, ${heldOnPage.elements.length} held: '
        '${ms(seeding.elapsedMicroseconds)} ms '
        '(reading what the store holds ${ms(read)} ms)',
      );
      void timed(
        String what,
        LivePageAnswer answer,
        DecodedRows Function() rows,
        int decodes,
      ) {
        final micros = <int>[];
        var decoded = 0;
        for (var run = 0; run <= runs; run++) {
          final index = rows();
          final watch = Stopwatch()..start();
          final converted =
              livePageOutcome(answer, canRead: appCanRead, held: index);
          watch.stop();
          decoded = converted.decoded;
          if (converted.outcome is! StoreReadAnswered) {
            throw StateError('liveHandOffCost: the page did not convert: '
                '${converted.outcome}');
          }
          if (decoded != decodes) {
            throw StateError('liveHandOffCost: the $what decoded $decoded '
                'rows, not $decodes');
          }
          if (run > 0) micros.add(watch.elapsedMicroseconds);
        }
        _log(
          'HANDOFF $what, ${shown.elements.length} items, $decoded decoded, '
          '$runs runs: median ${median(micros)} ms, fastest '
          '${ms(micros.first)} ms, slowest ${ms(micros.last)} ms',
        );
      }

      timed('edit answer', edit, () => held, 1);
      timed(
        'first answer',
        first,
        DecodedRows.new,
        shown.elements.length + shown.lineups.length,
      );
    case 'fillPage':
      int onPage() =>
          c.read(agentProvider).length +
          c.read(abilityProvider).length +
          c.read(drawingProvider).elements.length +
          c.read(textProvider).length +
          c.read(placedImageProvider).images.length +
          c.read(utilityProvider).length;
      final from = onPage();
      final target = (value as num).toInt();
      final agents = c.read(agentProvider.notifier);
      final texts = c.read(textProvider.notifier);
      const types = [
        AgentType.jett,
        AgentType.sova,
        AgentType.sage,
        AgentType.omen,
      ];
      c.read(actionProvider.notifier).performTransaction(
        groups: const [],
        mutation: () {
          for (var n = from; n < target; n++) {
            final at = Offset(60.0 + (n % 40) * 22, 60.0 + (n ~/ 40) * 22);
            if (n.isEven) {
              agents.addAgent(PlacedAgent(
                id: const Uuid().v4(),
                type: types[(n ~/ 2) % types.length],
                position: at,
              ));
            } else {
              texts.addText(PlacedText(
                id: const Uuid().v4(),
                position: at,
                sizeVersion: worldSizedMediaVersion,
              )..text = 'Fill $n');
            }
          }
        },
      );
      await _frames(2);
      final now = onPage();
      _log('FILL the page went from $from to $now items');
      if (from < target && now == from) {
        throw StateError('fillPage added nothing: the page took no edit');
      }
    case 'addSmoke':
      final id = value as String;
      final abilities = c.read(abilityProvider.notifier);
      abilities.addAbility(
        PlacedAbility(
          data: AgentData.agents[AgentType.brimstone]!.abilities[2],
          position: const Offset(500, 500),
          id: id,
          isAlly: true,
        ),
      );
      await _place(
        id,
        _point(step, 'at'),
        (p) => abilities.updatePosition(p, id),
      );
    case 'addAbility':
      final id = value as String;
      final abilities = c.read(abilityProvider.notifier);
      final agent = AgentType.values.byName(step['agent'] as String);
      abilities.addAbility(
        PlacedAbility(
          data: AgentData.agents[agent]!.abilities[step['slot'] as int],
          position: const Offset(500, 500),
          id: id,
          isAlly: true,
          rotation: _radians(step['facing']),
        ),
      );
      await _place(
        id,
        _point(step, 'at'),
        (p) => abilities.updatePosition(p, id),
      );
    case 'addHighTide':
      final id = value as String;
      final abilities = c.read(abilityProvider.notifier);
      abilities.addAbility(
        PlacedAbility(
          data: AgentData.agents[AgentType.harbor]!.abilities[1],
          position: const Offset(500, 500),
          id: id,
          isAlly: true,
          wallPath: step['wall'] == null
              ? null
              : [
                  for (final point in step['wall'] as List)
                    Offset(
                      ((point as List)[0] as num).toDouble(),
                      (point[1] as num).toDouble(),
                    ),
                ],
        ),
      );
      await _place(
        id,
        _point(step, 'at'),
        (p) => abilities.updatePosition(p, id),
      );
    case 'addUtility':
      final id = value as String;
      final utilities = c.read(utilityProvider.notifier);
      final type = UtilityType.values.byName(step['type'] as String);
      final placed = PlacedUtility(
        type: type,
        position: const Offset(500, 500),
        id: id,
        customWidth: type == UtilityType.customRectangle
            ? ((step['size'] ?? 2) as num).toDouble()
            : null,
        customLength: type == UtilityType.customRectangle
            ? ((step['size'] ?? 2) as num).toDouble()
            : null,
        customDiameter: type == UtilityType.customCircle ? 10 : null,
        customColorValue: type == UtilityType.spike ? null : 0xFF22C55E,
        customOpacityPercent: type == UtilityType.spike ? null : 30,
        mapDoor: step['door'] as String?,
        isZone: step['zone'] == true,
      );
      utilities.addUtility(placed);
      if (mapDoorOfRow(placed, c.read(mapProvider).currentMap) == null) {
        await _place(
          id,
          _point(step, 'at'),
          (p) => utilities.updatePosition(p, id),
        );
      }
    case 'addText':
      final id = value as String;
      final texts = c.read(textProvider.notifier);
      texts.addText(
        PlacedText(
          id: id,
          position: const Offset(500, 500),
          sizeVersion: worldSizedMediaVersion,
        )..text = (step['text'] ?? 'B site') as String,
      );
      await _place(id, _point(step, 'at'), (p) => texts.updatePosition(p, id));
    case 'addImage':
      final strategy = c.read(strategyProvider);
      final images = c.read(placedImageProvider.notifier);
      await images.addImage(
        imageBytes: await _host.readBytes(value as String),
        strategyId: strategy.strategyId,
        strategySource: strategy.source,
        fileExtension: '.png',
        position: const Offset(500, 500),
      );
      final id = c.read(placedImageProvider).images.last.id;
      await _place(id, _point(step, 'at'), (p) => images.updatePosition(p, id));
    case 'addLineup':
      final smoke = AgentData.agents[AgentType.brimstone]!.abilities[2];
      final legacy = step['legacy'] == true;
      LineUpGraph one(String n, Offset from, Offset to) => LineUpGraph(
            origins: [
              LineUpOrigin(
                id: 'lo$n',
                agent: PlacedAgent(
                  id: 'lo$n',
                  type: AgentType.brimstone,
                  position: from,
                  isAlly: true,
                  lineUpID: 'lo$n',
                ),
              ),
            ],
            landings: [
              LineUpLanding(
                id: legacy ? 'lo$n' : 'll$n',
                ability: PlacedAbility(
                  id: legacy ? 'lo$n' : 'll$n',
                  data: smoke,
                  position: to,
                  isAlly: true,
                  lineUpID: legacy ? 'lo$n' : 'll$n',
                ),
              ),
            ],
            links: [
              LineUpLink(
                id: legacy ? 'lo$n' : 'lk$n',
                originId: 'lo$n',
                landingId: legacy ? 'lo$n' : 'll$n',
                name: 'Smoke $n',
                images: const [],
                youtubeLink: step['youtube'] as String? ?? '',
              ),
            ],
          );
      final lineUps = c.read(lineUpProvider.notifier);
      lineUps.addRecovered(
        one('1$value', const Offset(650, 700), const Offset(760, 560)),
      );
      lineUps.addRecovered(
        one('2$value', const Offset(1050, 760), const Offset(820, 330)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await _frames();
    case 'dragAgent':
      final id = _itemId(value as String);
      final from = _itemCenter(id);
      await _drag(
        [
          from,
          step['toWorld'] == null
              ? from + _point(step, 'by')
              : _canvasPointOnScreen(_point(step, 'toWorld')),
        ],
        stepsPerLeg: ((step['steps'] ?? 30) as num).toInt(),
        shotWhileHeld: step['held'] as String?,
        stepsAt: {
          1: [
            for (final held in (step['whileHeld'] ?? const []) as List)
              (held as Map).cast<String, Object?>(),
          ],
        },
      );
    case 'hoverAgent' || 'tapAgent':
      final id = value as String;
      final at = _centerOf(
          (w) => w is AgentWidget && (w.id == id || w.lineUpId == id));
      await (name == 'hoverAgent'
          ? _hover(at)
          : _tap(at, secondary: step['button'] == 'secondary'));
    case 'tapItem':
      await _tap(
        _itemCenter(_itemId(value as String)),
        secondary: step['button'] == 'secondary',
      );
    case 'signOut':
      final signingOut = c.read(guardedSignOutRequestProvider)(
        appNavigatorKey.currentContext!,
      );
      bool confirm(Widget w) => _hasKey(w, 'sign-out-confirm');
      await _waitFor(() => _countOf(confirm) > 0, 30);
      if (step['says'] case final String says) {
        _centerOf((w) => _isText(w, says));
      }
      if (step['shot'] case final String shot) await _shot(shot);
      await _tap(
          clickableCenterOf(note: _log, confirm, what: 'sign-out confirm'));
      if (!await signingOut) throw StateError('the sign-out was not done');
      await _waitFor(() => c.read(authProvider).user == null, 60);
    case 'signIn':
      final second = value == 'second';
      final email = _host.email(second: second);
      final signedIn = Supabase.instance.client.auth.currentUser?.email;
      if (signedIn != null && signedIn != email) {
        throw StateError('signed in as $signedIn, not $email');
      }
      if (signedIn == null) {
        final error =
            await c.read(authProvider.notifier).signInWithEmailPassword(
                  email: email,
                  password: await _host.password(second: second),
                );
        if (error != null) throw StateError(error);
      }
      await _waitFor(() => c.read(authProvider).isConvexUserReady, 60);
    case 'refreshSession':
      await Supabase.instance.client.auth.refreshSession();
    case 'reconnect':
      await ConvexClient.instance.reconnect();
    case 'newLocal':
      await c.read(strategyProvider.notifier).createNewStrategy(
            map: MapValue.values.byName(value as String),
            name: step['name'] as String,
            local: true,
          );
    case 'newCloud':
      await c.read(strategyProvider.notifier).createNewStrategy(
            map: MapValue.values.byName((step['map'] ?? 'ascent') as String),
            name: value as String,
          );
    case 'newCloudFolder':
      final id = 'drive-${DateTime.now().microsecondsSinceEpoch}';
      await c
          .read(convexStrategyRepositoryProvider)
          .createFolder(publicId: id, name: value as String);
    case 'openCloudFolder':
      await _waitFor(
        () => (c.read(cloudFolderTreeProvider).valueOrNull ?? const []).any(
          (entry) => entry.folder.name == value,
        ),
        30,
      );
      final folder = c
          .read(cloudFolderTreeProvider)
          .value!
          .firstWhere((entry) => entry.folder.name == value)
          .folder;
      c
          .read(folderProvider.notifier)
          .openFolder(folderId: folder.id, store: LibraryWorkspace.cloud);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await _frames();
    case 'shareLink':
      final code = generateIcarusShareCode();
      await c.read(convexStrategyRepositoryProvider).createShareLink(
            targetType: 'strategy',
            targetPublicId: c.read(strategyProvider).strategyId!,
            token: code,
            role: value as String,
          );
      await _host.writeText(step['file'] as String, code);
    case 'mapThenOpen':
      await _mapThenOpen(step);
    case 'cloudOpenTime':
      await _cloudOpenTime(step);
    case 'cloudSwitchTime':
      await _cloudSwitchTime(value as int);
    case 'delayPageWatchEnd':
      HeldPageWatch.endDelay = Duration(milliseconds: value as int);
      _log('PAGEWATCH a page watch that ends now waits $value ms first');
    case 'logMemory':
      _log(memoryLine(value as String));
    case 'editToSaved':
      (await editToSavedLines(
        c,
        runs: value as int,
        edit: TimedEdit.values.byName((step['edit'] ?? 'addAgent') as String),
      ))
          .forEach(_log);
    case 'backupTime':
      final times = <Duration>[];
      var bytes = 0;
      final picker = FilePicker.platform;
      for (var run = 0; run < (value as int); run++) {
        final into = await Directory.systemTemp.createTemp('icarus-backup-');
        try {
          FilePicker.platform = _FakeSaver(into.path, 'backup.zip');
          final clock = Stopwatch()..start();
          await StrategyImportExportService(c).exportLibrary();
          times.add(clock.elapsed);
          bytes = File('${into.path}${Platform.pathSeparator}backup.zip')
              .lengthSync();
        } finally {
          FilePicker.platform = picker;
          await into.delete(recursive: true);
        }
      }
      _log(backupLine(times, bytes));
    case 'keysInARow':
      await _expectKeyFocus();
      final gap =
          Duration(milliseconds: ((step['gapMs'] ?? 10) as num).toInt());
      final combos = value as List;
      final pageAtFirstKey = c.read(strategyPageSessionProvider).activePageId;
      for (final (index, combo) in combos.indexed) {
        if (index > 0) await Future<void>.delayed(gap);
        final session = c.read(strategyPageSessionProvider);
        final phase = c.read(transitionProvider).phase;
        _log('KEYS ${(combo as List).join('+')} on page '
            '${session.activePageId}, transition ${phase.name}, '
            '${session.isApplyingPage ? 'applying' : 'not applying'}');
        final last = index == combos.length - 1;
        if (last &&
            step['lastWhileSwitching'] == true &&
            (phase != PageTransitionPhase.preparing ||
                session.activePageId != pageAtFirstKey)) {
          _failedSteps++;
          _log('FAIL keysInARow: the last key landed on page '
              '${session.activePageId} with the transition ${phase.name}, '
              'not while the switch from $pageAtFirstKey was under way');
        }
        _press(combo.cast<String>());
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await _frames();
    case 'removeAgent':
      c.read(agentProvider.notifier).removeAgentAsAction(value as String);
      await _frames();
    case 'expectActivePage':
      final strategyId = c.read(strategyProvider).strategyId!;
      final pages = [
        ...const LocalLibrary().storedStrategy(strategyId)!.pages,
      ]..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
      final expected = pages[value as int].id;
      final active = c.read(strategyPageSessionProvider).activePageId;
      _log('ACTIVE page $active');
      if (active != expected) {
        _failedSteps++;
        _log('FAIL expectActivePage: the editor is on page $active, expected '
            '$expected');
      }
    case 'storedPageHolds':
      final strategyId = c.read(strategyProvider).strategyId!;
      final pages = [
        ...const LocalLibrary().storedStrategy(strategyId)!.pages,
      ]..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
      final page = pages[(step['page'] ?? 0) as int];
      final holds = [
            ...page.agentData,
            ...page.abilityData,
            ...page.textData,
            ...page.utilityData,
          ].any((item) => item.id == value) ||
          page.drawingData.any((drawing) => drawing.id == value);
      final expected = step['expect'] != false;
      _log('STORED page ${page.name} ${holds ? 'holds' : 'does not hold'} '
          '$value');
      if (holds != expected) {
        _failedSteps++;
        _log('FAIL storedPageHolds: page ${page.name} '
            '${holds ? 'holds' : 'does not hold'} $value, expected it '
            '${expected ? 'to' : 'not to'}');
      }
    case 'pageSwitchWindow':
      final pages = c.read(strategyPageSessionProvider).availablePageIds;
      final session = c.read(strategyPageSessionProvider.notifier);
      final times = <Duration>[];
      for (var run = 0; run < (value as int); run++) {
        final from = c.read(strategyPageSessionProvider).activePageId;
        final to = pages.firstWhere((page) => page != from);
        final clock = Stopwatch()..start();
        await session.setActivePage(to);
        times.add(clock.elapsed);
        await _frames();
      }
      _log(switchWindowLine(
        times,
        items: c.read(agentProvider).length +
            c.read(abilityProvider).length +
            c.read(drawingProvider).elements.length +
            c.read(textProvider).length +
            c.read(placedImageProvider).images.length +
            c.read(utilityProvider).length,
      ));
    case 'openFirstFrame':
      await _openFirstFrame(step);
    case 'loadCopyCost':
      (await loadCopyCost(value as String, (step['runs'] ?? 51) as int))
          .forEach(_log);
    case 'pageTakeCost':
      final budget = step['budget'] as Map<String, dynamic>?;
      (await _storeLines(pageTakeCost(
        items: value as int,
        changed: (step['changed'] ?? 1) as int,
        runs: (step['runs'] ?? 51) as int,
        budget: budget == null
            ? null
            : PageTakeBudget(
                longestStepMs: budget['longestStepMs'] as num,
                recordMs: budget['recordMs'] as num,
              ),
      )))
          .forEach(_log);
    case 'openStoredCloudStrategy':
      switch (StrategyView.open(
        Navigator.of(appNavigatorKey.currentContext!),
        asked: c.read(strategyProvider.notifier).askedByTheUserNow(),
        initialStrategyId: storedCloudStrategy(c),
        initialStrategySource: StrategySource.cloud,
      )) {
        case Pushed() || Refused():
          break;
      }
    case 'breakConvexSignIn':
      _log(await breakConvexSignIn());
    case 'restoreConvexSignIn':
      await c
          .read(authProvider.notifier)
          .reinitializeConvexAuth(source: 'driver');
      _log('CLOUDSTORE the app set up its Convex sign-in again');
    case 'holdSender':
      _log(holdSender(c));
    case 'releaseSender':
      _log(releaseSender(c));
    case 'endPageWatch':
      _log(endPageWatch());
    case 'failPageWatch':
      _log(failPageWatch(value as bool));
    case 'pageWatchDown':
      _log(pageWatchDown(value as bool));
    case 'countPageWatches':
      _log(countPageWatches(value as String));
    case 'expectNoNewPageWatch':
      _log(expectNoNewPageWatch(value as String));
    case 'expectPageListening':
      _log(await expectPageListening(
        c,
        value as String,
        showsOnChip: step['showsOnChip'] as bool?,
        seconds: (step['seconds'] ?? 0) as num,
      ));
    case 'expectSyncTooltip':
      _log(await expectSyncTooltip(
          value as String, (step['seconds'] ?? 0) as num));
    case 'holdPageWatch':
      _log(holdPageWatch());
    case 'releasePageWatch':
      _log(releasePageWatch());
    case 'waitPageWatchHeld':
      _log(await waitPageWatchHeld(c, value as num));
    case 'storeCompareBeforeLosingAccess':
      _logCloudStore(await _cloudStore.beforeLosingAccess(c));
    case 'storeChoose':
      final owned = c.read(storeOwnedProvider)!;
      final chosen =
          await discardMine(owned.store, owned.reader, owned.strategyId);
      _log('CLOUDSTORE $value: ${switch (chosen) {
        ChoiceSaved(:final changes) => 'saved for $changes held changes',
        NothingHeld() => 'nothing was held',
        ChoiceNotSaved(:final why) => 'not saved: $why',
        ChoiceInDoubt() => 'in doubt',
      }}');
    case 'language':
      await c
          .read(appPreferencesProvider.notifier)
          .setLanguageCode(value as String?);
      _log('LANGUAGE ${value ?? 'the system\'s'}');
    case 'storeTimeWire':
      HeldReads.timing = value == true ? _log : null;
      _log('CLOUDSTORE wire timing ${value == true ? 'on' : 'off'}');
    case 'writeUnreadableOldWork':
      final open = c.read(strategyProvider).strategyId!;
      final account = c.read(authProvider).user!.id;
      final key = '${Uri.encodeComponent(account)}|'
          '${Uri.encodeComponent(open)}|unreadable-$value';
      await (await Hive.openBox<dynamic>(HiveBoxNames.strategyOutboxBox))
          .put(key, 'not a record');
      _log('OLDOUTBOX wrote $key, a record this version cannot read; the '
          'old outbox reads it at the next launch');
    case 'senderStepThrows':
      SenderStepThrows.arm((value as num).toInt());
      _log('CLOUDSTORE the store\'s sender throws at its next $value '
          'look${value == 1 ? '' : 's'} at the store');
    case 'storeHoldReads':
      HeldReads.hold();
      _log('CLOUDSTORE reads held: live ${value == 'pages' ? 'page ' : ''}'
          'results wait until released, in the order they arrive; answers '
          'to sends go through');
    case 'storeRefuseResults':
      RefusedResults.refusing = value as bool;
      _log('CLOUDSTORE results from the server '
          '${RefusedResults.refusing ? 'are refused by the store from now on' : 'are kept again'}; '
          '${RefusedResults.refused} refused so far');
    case 'storeReleaseReads':
      final waiting = HeldReads.waiting;
      HeldReads.release();
      _log('CLOUDSTORE reads released: $waiting waiting live results go in, '
          'in the order they arrived');
    case 'storeLeavesHeld':
      _logCloudStore([await _cloudStore.leavesHeld(c, value as String)]);
    case 'expectSendingStopped':
      _logCloudStore([await _cloudStore.sendingStopped(c, value as String)]);
    case 'storeHeldForLostAccess':
      _logCloudStore([
        await _cloudStore.heldForLostAccess(
          c,
          entries: (step['entries'] as num?)?.toInt(),
        ),
      ]);
    case 'storeNothingQueued':
      _logCloudStore([await _cloudStore.nothingQueued(c)]);
    case 'afterChecks':
      _afterChecks.addAll([
        for (final later in value as List)
          (later as Map).cast<String, dynamic>(),
      ]);
    case 'deleteStoredCloudFolder':
      final folder = await folderHolding(c, storedCloudStrategy(c));
      _logCloudStore(await _cloudStore.beforeDeleting(c, folder));
      _log(await deleteCloudFolder(c, folder));
    case 'deleteCloudFolder':
      if (!_checked) {
        _logCloudStore(await _cloudStore.beforeDeleting(c, value as String));
      }
      _log(await deleteCloudFolder(c, value as String));
    case 'rememberScreenPage':
      _log(rememberScreenPage(c, value as String));
    case 'expectStrokeOn':
      _log(await expectStrokeOn(c, value as String));
    case 'expectShownPage':
      _log(expectShownPage(c, value as int));
    case 'expectServerPages':
      _log(
        await expectServerPages(
          c,
          value as String,
          pages: ((step['pages'] ?? 1) as num).toInt(),
        ),
      );
    case 'storeMove':
      final by = step['by'] as List;
      _log(
        await storeMove(
          c,
          value as String,
          ((by[0] as num).toDouble(), (by[1] as num).toDouble()),
          startingWith: step['startingWith'] == true,
          merge: step['merge'] == true,
        ),
      );
    case 'storeMayLag':
      final lag = (row: value as String, why: step['why'] as String);
      _cloudStore.lagging.add(lag);
      _log(
        'CLOUDSTORE item ${lag.row} may be at an older revision in the store '
        'than on the server at the end: ${lag.why}',
      );
    case 'storeExpect':
      final expected = await expectStrategy(
        c,
        value as Object,
        Duration(seconds: ((step['within'] ?? 60) as num).toInt()),
      );
      _cloudStore.expected.add(expected);
      _log(
        'CLOUDSTORE the store holds ${expected.id} "${expected.name}", and '
        'must still hold it, equal to the server\'s copy, at the end',
      );
    case 'expectOldQueueEmpty':
      _log(expectOldQueueEmpty(c));
    case 'expectOpenPath':
      _log(expectOpenPath(c, value as String));
    case 'waitOldWorkMoved':
      _log(await waitOldWorkMoved(c, (value as num).toInt()));
    case 'expectOldOutboxEmpty':
      _log(expectOldOutboxEmpty(c));
    case 'expectChipTellsServer':
      _log(await expectChipTellsServer(
          c, shownSyncTooltip(), _cloudStore.lagging));
    case 'expectServerStacksAsCanvas':
      _log(await expectServerStacksAsCanvas(c,
          onTop: step['onTop'] as String?));
    case 'expectServerUnchanged':
      _log(await expectServerUnchanged(c, value as String));
    case 'expectCanvasIsTheStores':
      _log(await expectCanvasIsTheStores(c));
    case 'expectStoreEditable':
      _log(expectStoreEditable(c));
    case 'expectStoreViewOnly':
      _log(expectStoreViewOnly(c));
    case 'waitCanvasInStore':
      _log(
        await waitCanvasInStore(c, Duration(seconds: (value as num).toInt())),
      );
    case 'expectCanvasHeld':
      _log(await expectCanvasHeld(
        c,
        Duration(seconds: ((step['seconds'] ?? 0) as num).toInt()),
      ));
    case 'tapCheckboxBeside':
      final title = _centerOf((w) => _isText(w, value as String));
      final boxes = <Offset>[];
      for (var nth = 0;; nth++) {
        try {
          boxes.add(_centerOf((w) => w is ShadCheckbox, nth: nth));
        } on StateError {
          break;
        }
      }
      if (boxes.isEmpty) throw StateError('no checkbox is shown');
      boxes.sort(
          (a, b) => (a.dy - title.dy).abs().compareTo((b.dy - title.dy).abs()));
      await _tap(boxes.first);
    case 'waitStoreItemAhead':
      _log(await waitStoreItemAhead(
        c,
        _itemId(value as String),
        Duration(seconds: ((step['seconds'] ?? 60) as num).toInt()),
      ));
    case 'expectStoreHeldForPlayer':
      _log(expectStoreHeldForPlayer(c));
    case 'exportCloudIca':
      _log(await exportCloudIca(c));
    case 'expectPictureUploadsQueued':
      _log(await expectPictureUploadsQueued(c));
    case 'interruptPlacement':
      final strategy = c.read(strategyProvider);
      final picture = await _host.readBytes(value as String);
      InterruptedPlacement.interruptNext();
      final bool stillArmed;
      try {
        await c.read(placedImageProvider.notifier).addImage(
              imageBytes: picture,
              strategyId: strategy.strategyId,
              strategySource: strategy.source,
              fileExtension: '.png',
            );
      } finally {
        stillArmed = InterruptedPlacement.disarm();
      }
      if (stillArmed) {
        throw StateError('the placement ended before its upload was staged, '
            'so nothing was interrupted');
      }
      _log(uploadsQueued(
          c,
          'after a placement interrupted once its upload '
          'was staged'));
    case 'writeText':
      await _host.writeText(step['file'] as String, value as String);
      _log('WROTE ${step['file']}');
    case 'continueRun':
      _runId = (await _host.readText(value as String)).trim();
      _log('RUN continues $_runId');
    case 'expectUploadsQueued':
      _log(await expectUploadsQueued(
        c,
        (value as num).toInt(),
        Duration(seconds: ((step['seconds'] ?? 0) as num).toInt()),
      ));
    case 'expectPicturesServed':
      _log(await expectPicturesServed(
        c,
        drawn: step['drawn'] == true,
        within: Duration(seconds: ((step['seconds'] ?? 120) as num).toInt()),
      ));
    case 'waitPositions':
      _log(await waitPositions(
        c,
        await _host.readText(value as String),
        Duration(seconds: ((step['seconds'] ?? 20) as num).toInt()),
      ));
    case 'expectIcaPositions':
      _log(await expectIcaPositions(
        value as String,
        await _host.readText(step['positions'] as String),
      ));
    case 'storeAdd':
      final at = step['at'] as List;
      _log(
        await storeAdd(
          c,
          value as String,
          kind: step['kind'] as String,
          at: ((at[0] as num).toDouble(), (at[1] as num).toDouble()),
          page: ((step['page'] ?? 0) as num).toInt(),
        ),
      );
    case 'storeDelete':
      _log(await storeDelete(c, value as String));
    case 'storeSetField':
      _log(
        await storeSetField(
          c,
          value as String,
          step['field'] as String,
          step['to'],
        ),
      );
    case 'waitStoreRefusedLate':
      _log(
        await waitStoreRefusedLate(
          c,
          Duration(seconds: (value as num).toInt()),
        ),
      );
    case 'storeRenamePage':
      _log(await storeRenamePage(
        c,
        ((step['page'] ?? 0) as num).toInt(),
        value as String,
      ));
    case 'storeCopiesOf':
      _log(await storeCopiesOf(
        c,
        value as String,
        pageName: step['page'] as String,
        server: step['server'] == true,
        remember: step['remember'] as String?,
        expect: step['expect'] as String?,
      ));
    case 'storeExpectPageOrder':
      _log(await storeExpectPageOrder(
        c,
        [for (final name in value as List) name as String],
        Duration(seconds: ((step['seconds'] ?? 30) as num).toInt()),
      ));
    case 'storeExpectStrategyName':
      _log(await storeExpectStrategyName(
        c,
        value as String,
        within: Duration(seconds: ((step['seconds'] ?? 30) as num).toInt()),
      ));
    case 'storeExpectEveryPage':
      _log(await storeExpectEveryPage(
        c,
        attack: step['attack'] as bool?,
        neutral: step['neutral'] as bool?,
        sameSizes: step['sameSizes'] == true,
        within: Duration(seconds: ((step['seconds'] ?? 30) as num).toInt()),
      ));
    case 'storeExpectMapTheme':
      _log(await storeExpectMapTheme(
        c,
        value as String,
        theme: step['theme'] as String?,
        within: Duration(seconds: ((step['seconds'] ?? 30) as num).toInt()),
      ));
    case 'storeWaitCopy':
      _log(await storeWaitCopy(
        c,
        _itemId(value as String),
        ((step['page'] ?? 1) as num).toInt(),
        since: _marks[step['since'] as String]!,
        within: Duration(seconds: ((step['seconds'] ?? 10) as num).toInt()),
      ));
    case 'storeExpectPage':
      _log(await storeExpectPage(
        c,
        ((value ?? 0) as num).toInt(),
        name: step['name'] as String?,
        attack: step['attack'] as bool?,
      ));
    case 'waitRefusedChangeSettled':
      _log(await waitRefusedChangeSettled(
        c,
        Duration(seconds: (value as num).toInt()),
        undone: ((step['undone'] ?? 0) as num).toInt(),
        refused: step['refused'] == true,
      ));
    case 'storeAddPage':
      _log(await storeAddPage(c, name: value is String ? value : null));
    case 'addPage':
      await c.read(strategyProvider.notifier).addPage();
    case 'storeExpectNoReadOfDeletedPage':
      _log(storeExpectNoReadOfDeletedPage(c));
    case 'storeDeletePage':
      if (value is! int || value < 0) {
        throw StateError(
          'storeDeletePage takes a page number counting from 0, not $value',
        );
      }
      _log(await storeDeletePage(c, value));
    case 'removeMember':
      _log(await removeMember(c));
    case 'setMemberRole':
      _log(await setMemberRole(c, value as String));
    case 'storeDiscardUnreadable':
      _log(await storeDiscardUnreadable(c));
    case 'waitStoreSent':
      final within = Duration(seconds: (value as num).toInt());
      final until = DateTime.now().add(within);
      while (true) {
        try {
          _log(
            await waitStoreSent(
              c,
              until.difference(DateTime.now()),
              landedMayWait: step['landed'] == 'may wait',
            ),
          );
          break;
        } on StateError {
          if (!_cloudStore.recoversStops ||
              c.read(libraryStoreStoppedProvider) == null ||
              DateTime.now().isAfter(until)) {
            rethrow;
          }
          _log('STORE waiting for saving to be recovered before waiting for '
              'the send');
          await _waitFor(
            () => c.read(libraryStoreStoppedProvider) == null,
            until.difference(DateTime.now()).inSeconds,
          );
        }
      }
    case 'expectStoreNeedsYou':
      (await storeNeedsYou(c)).forEach(_log);
    case 'storeRestorePage':
      _log(await storeRestorePage(c));
    case 'storeKeepMine':
      (await storeKeepMine(c)).forEach(_log);
    case 'storeUseCloud':
      _log(await storeUseCloud(c, value as String));
    case 'storeSyncState':
      (await storeSyncStates(c)).forEach(_log);
    case 'storeResultsDropped':
      _log(storeResultsDropped(c));
    case 'storeAnswerLostAndResent':
      storeAnswerLostAndResent(c).forEach(_log);
    case 'storeResentAsApplied':
      _log(storeResentAsApplied(c));
    case 'storeSessionOpenings':
      storeSessionOpenings(
        c,
        stampExpected: step['byStamp'] == 'expected',
      ).forEach(_log);
    case 'storeQueueRecord':
      (await storeQueueRecords(c)).forEach(_log);
    case 'waitStoreHeld':
      _log(
        await waitStoreHeld(
          c,
          Duration(seconds: (value as num).toInt()),
          bySender: step['answer'] == 'sender',
        ),
      );
    case 'waitStoreReading':
      _log(
        await waitStoreReading(c, Duration(seconds: (value as num).toInt())),
      );
    case 'waitStoreSending':
      _log(
        await waitStoreSending(c, Duration(seconds: (value as num).toInt())),
      );
    case 'expectStoreWait':
      final wanted = value as String;
      String shown() =>
          storeCoverOf(c.read(libraryStoreProvider))?.wait.name ?? 'none';
      try {
        await _waitFor(
          () => shown() == wanted,
          (step['seconds'] ?? 0) as num,
        );
      } on TimeoutException {
        throw StateError('the store shows ${shown()}, not $wanted');
      }
      _log('STOREWAIT $wanted');
    case 'killNow':
      _log('KILLED by the script');
      await _flush();
      _host.quit(9);
    case 'logPageAssets':
      (await pageAssetLines(c, value as String)).forEach(_log);
    case 'expectPageListRefusedNaming':
      _log(await pageListRefusal(c, value as String));
    case 'expectBatchRefusedNaming':
      _log(
        await batchRefusal(
          c,
          value as String,
          readsAccountMismatch: step['readsAccountMismatch'] as bool,
        ),
      );
    case 'sendUncheckedDelete':
      _log(
        await uncheckedDelete(
          c,
          value as String,
          basisAgeMs: step['basisAgeMs'] as int,
          expectRefused: step['expectRefused'] as bool,
        ),
      );
    case 'openLink':
      final uri = Uri.parse(switch (step['post']) {
        final String title => buildCommunityPostLink(c
            .read(communityFeedProvider)
            .posts
            .firstWhere((post) => post.title == title)
            .publicId),
        _ => value as String,
      });
      Future<void> deliver() async {
        final postPublicId =
            communityPostIdFromUri(uri, currentOrigin: currentShareOrigin());
        if (postPublicId != null) {
          final opened = Completer<bool>();
          _linksOpening.add(opened.future
              .timeout(const Duration(seconds: 60))
              .then<void>((_) {}, onError: (Object error) {
            _failedSteps++;
            _log('FAIL the link to $postPublicId had not opened or been '
                'refused 60 s after it arrived: $error');
          }));
          c.read(communityPostToOpenProvider.notifier).state =
              PostLinkArrived(postPublicId, opened: opened);
        } else {
          await c
              .read(shareLinkControllerProvider.notifier)
              .handleIncomingUri(uri, source: 'drive');
        }
      }

      switch (step['afterMs']) {
        case final num after:
          _delayedLinks.add(Future<void>.delayed(
            Duration(milliseconds: after.toInt()),
            deliver,
          ).catchError((Object error) {
            _failedSteps++;
            _log('FAIL the link opened ${after.toInt()} ms after its step: '
                '$error');
          }));
        case _:
          await deliver();
      }
    case 'openShareLink':
      final code = (await _host.readText(value as String)).trim();
      await c.read(shareLinkControllerProvider.notifier).handleIncomingUri(
            Uri.parse(
              buildIcarusShareLink(code, origin: icarusProductionShareOrigin),
            ),
            source: 'drive',
          );
    case 'importReplay':
      await c.read(replayLibraryProvider.notifier).import(value as String);
    case 'openReplay':
      final listing =
          await c.read(replayLibraryProvider.notifier).import(value as String);
      c.read(libraryNavigationProvider).showReplays();
      openReplayListing(appNavigatorKey.currentContext!, listing);
    case 'seekReplay':
      (_elementOf((widget) => widget is ReplayDock).widget as ReplayDock)
          .playback
        ..pause()
        ..seek(value as int);
    case 'dropFiles':
      // The messages the native drop target sends, so the drop arrives where
      // Windows delivers one.
      final at = _point(step, 'at');
      void send(String method, Object? arguments) => ui.channelBuffers.push(
            'desktop_drop',
            const StandardMethodCodec()
                .encodeMethodCall(MethodCall(method, arguments)),
            (_) {},
          );
      send('entered', [at.dx, at.dy]);
      await _frames();
      send('performOperation', (value as List).cast<String>());
    case 'fakeSaveDir':
      FilePicker.platform = _FakeSaver(value as String, step['as'] as String?);
    case 'fakePick':
      FilePicker.platform = _FakeOpener(value as String);
    case 'exportIca':
      final id = c.read(strategyProvider).strategyId!;
      await c.read(strategyProvider.notifier).forceSaveNow(id);
      await StrategyImportExportService(c)
          .zipStrategy(id: id, outputFilePath: value as String);
    case 'importIca':
      await StrategyImportExportService(c).loadFromFilePath(value as String);
    case 'clipboard':
      final result = await Process.run('pwsh', [
        '-NoProfile',
        '-STA',
        '-File',
        Platform.environment['ICARUS_DRIVE_SET_CLIPBOARD']!,
        value as String,
        if (step['file'] == true) '-File',
      ]);
      if (result.exitCode != 0) throw StateError('${result.stderr}');
    case 'openLineup':
      unawaited(
        showDialog<void>(
          context: _elementOf((w) => w is InteractiveMap),
          builder: (_) => CreateLineupDialog(linkId: value as String),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await _frames();
    case 'mark':
      _marks[value as String] = Stopwatch()..start();
    case 'raceLeave':
      await _raceLeave(step);
    case 'watchPicture':
      _pictureWatches.add(
        _watchPicture(value as String, step['gone'] as String?),
      );
    case 'watchFrames':
      if (value == true) {
        _watchingFrames = true;
        unawaited(_watchFrames());
      } else {
        _watchingFrames = false;
        await _frames();
        _log(
          'FRAMES ${step['tag']} frames=$_framesSeen '
          'worstGap=${_worstFrameGap.inMilliseconds} ms '
          'over50ms=$_gapsOver50',
        );
      }
    case 'expectPicturesIn':
      final folder = await PlacedImageProvider.getImageFolder(
        c.read(strategyProvider).strategyId!,
      );
      if (!path.isWithin(value as String, folder.path)) {
        throw StateError('pictures are in ${folder.path}');
      }
      if (folder.listSync().isEmpty) {
        throw StateError('no pictures in ${folder.path}');
      }
    case 'forgetStrategyCopy':
      final strategyId = storedCloudStrategy(c);
      final scope = c.read(cloudCopyScopeProvider)!;
      final copy = c.read(cloudStrategyCopyStoreProvider);
      await copy.deleteStrategy(scope, strategyId);
      _log('COPY $strategyId kept on this computer: '
          '${copy.keepsStrategy(scope, strategyId)}');
    case 'forgetPictureFiles':
      final strategyId = c.read(strategyProvider).strategyId!;
      final folder = await PlacedImageProvider.getImageFolder(strategyId);
      if (await folder.exists()) await folder.delete(recursive: true);
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
      c.read(cloudMediaCacheProvider.notifier).resetStrategy(strategyId);
    case 'logImages':
      await _logImages(value as String);
    case 'shot':
      await _shot(value as String);
    case 'framesStart':
      _frameTimings.clear();
      forgetNoticeFrames();
      SchedulerBinding.instance.addTimingsCallback(_frameTimings.addAll);
    case 'framesLog':
      final counted = _frameTimings.length;
      final reported = DateTime.now().add(const Duration(seconds: 2));
      while (noticeFramesUntimed(_frameTimings) &&
          DateTime.now().isBefore(reported)) {
        await _frames(1);
      }
      SchedulerBinding.instance.removeTimingsCallback(_frameTimings.addAll);
      final timings = _frameTimings.take(counted);
      String times(Iterable<Duration> durations) {
        final ms = [for (final d in durations) d.inMicroseconds / 1000]..sort();
        if (ms.isEmpty) return 'none';
        String at(double share) =>
            ms[((ms.length - 1) * share).round()].toStringAsFixed(2);
        return 'p50 ${at(.5)} p90 ${at(.9)} p99 ${at(.99)} worst ${at(1)}';
      }
      _log('FRAMES $value n=${timings.length} '
          'build ${times(timings.map((t) => t.buildDuration))} '
          'raster ${times(timings.map((t) => t.rasterDuration))}');
      _log(
          'FRAMES $value after a list notice ${switch (noticeFramesLine(_frameTimings)) {
        '' => 'none',
        final line => line,
      }}');
    case 'burst':
      // Its failure is held until the shots are in, then fails this step.
      final during = step['during'] == null
          ? null
          : _run((step['during'] as Map).cast<String, dynamic>())
              .then<Object?>((_) => null, onError: (Object error) => error);
      for (var i = 0; i < ((step['count'] ?? 10) as int); i++) {
        final file = '$value-${i.toString().padLeft(3, '0')}.png';
        final transition = await _shot(file);
        _log('BURST $file ${transition.phase.name} '
            '${transition.progress.toStringAsFixed(3)}');
        await Future<void>.delayed(
          Duration(milliseconds: (step['every'] ?? 100) as int),
        );
      }
      if (await during case final Object failure) throw failure;
    case 'slowMotion':
      timeDilation = (value as num).toDouble();
    case 'intro':
      final run = c.read(launchIntroProvider.notifier);
      final asked = LaunchIntro.named(value as String) ??
          (throw StateError('no launch intro called "$value"'));
      run.state = asked == LaunchIntro.none
          ? null
          : LaunchIntroRun(asked, take: (run.state?.take ?? 0) + 1);
      await _frames();
    case 'logLineups' when step['frames'] is int:
      final frames = step['frames'] as int;
      var frame = 0;
      void logFrame(Duration _) {
        final links = [
          for (final link in c.read(lineUpProvider).links) link.id,
        ];
        _log('LINEUPS $value frame ${frame++} $links');
        if (frame >= frames) return;
        SchedulerBinding.instance
          ..addPostFrameCallback(logFrame)
          ..scheduleFrame();
      }

      SchedulerBinding.instance
        ..addPostFrameCallback(logFrame)
        ..scheduleFrame();
    case 'logLineups':
      final lineUps = c.read(lineUpProvider);
      String at(Offset? p) => p == null
          ? 'gone'
          : '(${p.dx.toStringAsFixed(1)}, ${p.dy.toStringAsFixed(1)})';
      _log('LINEUPS $value ${[
        for (final link in lineUps.links)
          '${link.id} '
              'origin@${at(lineUps.originById(link.originId)?.agent.position)} '
              'landing@${at(lineUps.landingById(link.landingId)?.ability.position)}',
      ]}');
    case 'logCoords':
      final canvas = _canvasSize();
      _log(
        'COORDS $value canvas=${_size(canvas)} '
        'coordinates=${_size(CoordinateSystem.instance.playAreaSize)} '
        'agents=${[
          for (final a in c.read(agentProvider))
            '${a.id}@(${a.position.dx.toStringAsFixed(1)}, '
                '${a.position.dy.toStringAsFixed(1)})'
        ]}',
      );
    case 'setCaption':
      setCaption(c, value as String, step['text'] as String);
    case 'setWeapon':
      c.read(agentProvider.notifier).setWeapon(
            value as String,
            WeaponType.values.byName(step['weapon'] as String),
          );
    case 'setWallPath':
      c.read(abilityProvider.notifier).setWallPath(value as String, [
        for (final point in step['path'] as List)
          Offset(
            ((point as List)[0] as num).toDouble(),
            (point[1] as num).toDouble(),
          ),
      ]);
    case 'logWeapons':
      _log('WEAPONS $value ${jsonEncode({
            for (final agent in c.read(agentProvider))
              agent.id: agent.weapon.name,
          })}');
    case 'logCard':
      final root = RendererBinding.instance.renderViews.first.child;
      _log('CARD $value ${c.read(captionCardProvider)} '
          'zoom=${c.read(screenZoomProvider)} links=$_openedLinks chrome=${[
        if (root is RenderBox)
          for (final rect in c.read(canvasItemRegistryProvider).chromeIn(root))
            '${rect.left.round()},${rect.top.round()},'
                '${rect.right.round()},${rect.bottom.round()}',
      ]}');
    case 'logCaptions':
      _log('CAPTIONS $value ${jsonEncode({
            for (final item in _placedItems()) item.id: item.caption,
          })}');
    case 'logWalls':
      _log('WALLS $value ${[
        for (final ability in c.read(abilityProvider))
          '${ability.id}@(${ability.position.dx.toStringAsFixed(1)}, '
              '${ability.position.dy.toStringAsFixed(1)}) '
              'wall=${ability.wallPath?.map(
                    (p) => '(${p.dx.toStringAsFixed(1)}, '
                        '${p.dy.toStringAsFixed(1)})',
                  ).toList()}',
      ]}');
    case 'logDoors':
      _log('DOORS $value ${changedMapDoors(
        c.read(utilityProvider),
        c.read(mapProvider).currentMap,
      ).toList()..sort()} rows=${c.read(utilityProvider).where(
            (utility) => utility.mapDoor != null,
          ).length}');
    case 'logUtilities':
      _log('UTILITIES $value ${[
        for (final utility in c.read(utilityProvider))
          '${utility.id} ${utility.type.name}@'
              '(${utility.position.dx.toStringAsFixed(1)}, '
              '${utility.position.dy.toStringAsFixed(1)}) '
              'door=${utility.mapDoor}',
      ]}');
    case 'logLibrary':
      _logLibrary('$value', libraryOnScreen());
    case 'logPagesBar':
      _logPagesBar('$value', pagesBarOnScreen());
    case 'rememberPage':
      _rememberedPages[value as String] = _pageItems(c);
    case 'expectPage':
      final remembered = _rememberedPages[value as String];
      if (remembered == null)
        throw StateError('no page remembered as "$value"');
      final same = _pageItems(c) == remembered;
      if (step['changed'] == true && same) {
        throw StateError(
            'the page\'s items are still as they were at "$value"');
      }
      if (step['changed'] != true && !same) {
        throw StateError('the page\'s items are not as they were at "$value"');
      }
    case 'writePositions':
      await _host.writeText(
          value as String,
          jsonEncode({
            for (final MapEntry(key: id, value: at)
                in placedPositions(c).entries)
              id: [at.dx, at.dy],
          }));
    case 'expectPositions':
      final written = jsonDecode(await _host.readText(value as String)) as Map;
      final onPage = placedPositions(c);
      final wrong = <String>[];
      for (final MapEntry(key: id, value: at) in written.entries) {
        final expected =
            Offset((at[0] as num).toDouble(), (at[1] as num).toDouble());
        final now = onPage[id];
        if (now == null || (now - expected).distance >= 0.5) {
          wrong.add('$id: written at (${expected.dx}, ${expected.dy}), now '
              '${now == null ? 'not on the page' : '(${now.dx}, ${now.dy})'}');
        }
      }
      if (wrong.isNotEmpty) throw StateError(wrong.join('; '));
    case 'logPage':
      _log(
        'PAGE $value strategy=${c.read(strategyProvider).strategyName} '
        'agents=${c.read(agentProvider).length} '
        'abilities=${c.read(abilityProvider).length} '
        'texts=${c.read(textProvider).length} '
        'drawings=${c.read(drawingProvider).elements.length} '
        'images=${c.read(placedImageProvider).images.length} '
        'utilities=${[
          for (final u in c.read(utilityProvider))
            '${u.type.name}/${u.angle}@'
                '${u.position.dx.toStringAsFixed(1)},'
                '${u.position.dy.toStringAsFixed(1)}'
                '${u.customLength == null ? '' : ' ${u.customLength!.toStringAsFixed(1)}x${u.customWidth!.toStringAsFixed(1)}'}'
                '${u.isZone ? ' zone' : ''}',
        ]} '
        'lineups=${c.read(lineUpProvider).graph.links.length} '
        'selected=${c.read(canvasSelectionProvider).length} '
        'tool=${c.read(interactionStateProvider).name} '
        'agentSize=${c.read(strategySettingsProvider).agentSize} '
        'abilitySize=${c.read(strategySettingsProvider).abilitySize}',
      );
    case 'expectOpened':
      if (!listEquals(_openedLinks, (value as List).cast<String>())) {
        throw StateError('opened $_openedLinks, expected $value');
      }
    case 'expectStrategy':
      final open = c.read(strategyProvider).strategyName;
      if (open != value) {
        throw StateError('the open strategy is $open, expected $value');
      }
    case 'expectEditing':
      if (_editing() != value) {
        throw StateError(
            '${_editing() ? 'a' : 'no'} text field has the keyboard');
      }
    case 'logTexts':
      _log('TEXTBOXES $value ${jsonEncode([
            for (final text in c.read(textProvider))
              {
                'id': text.id,
                'x': text.position.dx,
                'y': text.position.dy,
                'width': text.size,
                'text': text.text,
              },
          ])}');
    case 'expectSelected':
      final selected = c.read(canvasSelectionProvider).length;
      if (selected != value) {
        throw StateError('$selected selected, expected $value');
      }
    case 'expectTopRoute':
      final top = mouseNavigationRouteObserver.topRoute?.settings.name;
      if (top != value) {
        throw StateError('the top route is $top, expected $value');
      }
    case 'expectText':
      final count = _countOf(
        (widget) => widget is RichText && _isText(widget, value as String),
      );
      if (count != step['count']) {
        throw StateError('"$value" $count times, expected ${step['count']}');
      }
    case 'expectOnMapLine':
      final id = _itemId(value as String);
      final map = c.read(mapProvider).currentMap;
      final agents = c.read(agentProvider).where((agent) => agent.id == id);
      final abilities = c.read(abilityProvider).where((a) => a.id == id);
      final dot = agents.isNotEmpty
          ? agents.single.position +
              CoordinateSystem.virtualToWorld(storedAgentAnchor)
          : abilities.single.position +
              CoordinateSystem.virtualToWorld(
                storedAbilityAnchor(
                  ability: abilities.single.data.abilityData!,
                  mapScale: Maps.mapScale[map] ?? 1,
                ),
              );
      final lines = await c.read(mapLinesProvider(map).future);
      final away = (lines.nearest(dot, double.infinity)! - dot).distance;
      _log('ON-LINE $id dot=${dot.dx.toStringAsFixed(2)},'
          '${dot.dy.toStringAsFixed(2)} away=${away.toStringAsFixed(3)}');
      if (away > 0.5) throw StateError('$id is $away off the nearest line');
    case 'expectAgents':
      final agentsBy = DateTime.now().add(Duration(
          milliseconds: (((step['seconds'] ?? 0) as num) * 1000).round()));
      while (c.read(agentProvider).length != value &&
          DateTime.now().isBefore(agentsBy)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final agents = c.read(agentProvider).length;
      if (agents != value) throw StateError('$agents agents, expected $value');
    case 'expectInView':
      final canvas = _canvasLayer();
      final viewer = _renderOf<InteractiveViewer>();
      final view = viewer.localToGlobal(Offset.zero) & viewer.size;
      final outlines = <String, Rect>{};
      for (final (:item, :corners)
          in c.read(canvasItemRegistryProvider).itemsIn(canvas)) {
        final onScreen = corners.map(canvas.localToGlobal).toList();
        var drawn = Rect.fromPoints(onScreen[0], onScreen[2]);
        for (final corner in onScreen) {
          drawn = drawn.expandToInclude(Rect.fromPoints(corner, corner));
        }
        outlines[item.id] = outlines[item.id]?.expandToInclude(drawn) ?? drawn;
      }
      _log(
          'IN-VIEW view=${view.left},${view.top},${view.right},${view.bottom} ${{
        for (final MapEntry(key: id, value: drawn) in outlines.entries)
          id: '${drawn.left.toStringAsFixed(1)},'
              '${drawn.top.toStringAsFixed(1)},'
              '${drawn.right.toStringAsFixed(1)},'
              '${drawn.bottom.toStringAsFixed(1)}',
      }}');
      if (outlines.length != value) {
        throw StateError('${outlines.length} items, expected $value');
      }
      for (final MapEntry(key: id, value: drawn) in outlines.entries) {
        if (step['only'] case final String only when only != id) continue;
        if (step['middles'] == true) {
          if (!view.contains(drawn.center)) {
            throw StateError('$id has its middle out of view: $drawn');
          }
          continue;
        }
        if (view.intersect(drawn) != drawn) {
          throw StateError('$id is out of view: $drawn');
        }
      }
    case 'sendRow':
      final id = value as String;
      final kind = step['kind'] as String;
      final pageId = c.read(strategyPageSessionProvider).activePageId!;
      final payload = {
        ...cloudElementPayload(kind: kind, data: {
          ...(step['data'] as Map).cast<String, dynamic>(),
          'id': id,
          'elementType': kind,
        }),
        if (step['version'] case final num version) 'payloadVersion': version,
      };
      final existing = c
          .read(remoteEditorSnapshotProvider)
          .valueOrNull
          ?.activePage
          ?.elements
          .where((row) => row.publicId == id && !row.deleted)
          .firstOrNull;
      final answers = await c.read(convexStrategyRepositoryProvider).applyBatch(
        strategyPublicId: c.read(strategyProvider).strategyId!,
        clientId: 'drive-another-build-$id',
        ops: [
          if (existing == null)
            ElementAddOp(
              opId: const Uuid().v4(),
              elementPublicId: id,
              pagePublicId: pageId,
              payload: payload,
              sortIndex: 1000,
            )
          else
            ElementPatchOp(
              opId: const Uuid().v4(),
              elementPublicId: id,
              pagePublicId: pageId,
              expectedElementRevision: existing.revision,
              payload: payload,
            ),
        ],
      );
      if (!answers.single.isAck) {
        throw StateError('the server refused $value: ${answers.single}');
      }
    case 'expectRow':
      final id = value as String;
      final copy = step['copy'] == true;
      final version = step['version'] as num?;
      RemoteElement? row() => c
          .read(remoteEditorSnapshotProvider)
          .valueOrNull
          ?.activePage
          ?.elements
          .where(
            (row) =>
                !row.deleted &&
                (copy
                    ? row.publicId != id && pageCopyRoot(row.publicId) == id
                    : row.publicId == id),
          )
          .firstOrNull;
      bool held() =>
          row() != null &&
          (version == null || row()!.payload['payloadVersion'] == version);
      final gone = step['gone'] == true;
      try {
        await _waitFor(() => held() != gone, 30);
      } on TimeoutException {
        throw StateError(
          gone
              ? 'the server still holds $value'
              : 'the server does not hold $value as asked: ${row()?.payload}',
        );
      }
      _log('ROW $value ${copy ? 'copy ' : ''}${row()?.publicId} '
          'version=${row()?.payload['payloadVersion']} '
          '${held() ? 'held' : 'gone'}');
    case 'expectItem':
      String? id() => value == 'lastImage'
          ? appProviderContainer.read(placedImageProvider).images.lastOrNull?.id
          : value as String;
      final wantedAt = switch (step['at']) {
        [final num x, final num y] => Offset(x.toDouble(), y.toDouble()),
        _ => null,
      };
      bool present() => _placedItems().any((item) =>
          item.id == id() &&
          (wantedAt == null || (item.position - wantedAt).distance < 0.5));
      final gone = step['gone'] == true;
      final until = DateTime.now().add(Duration(
          milliseconds: (((step['seconds'] ?? 0) as num) * 1000).round()));
      while (present() == gone && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final shownId = id();
      final items = _placedItems().where((item) => item.id == shownId);
      final at = items.isEmpty
          ? 'gone'
          : '(${items.first.position.dx.toStringAsFixed(1)}, '
              '${items.first.position.dy.toStringAsFixed(1)})';
      _log('ITEM $value $at');
      if (items.isEmpty != gone) {
        throw StateError('$value is $at');
      }
      if (wantedAt != null &&
          (items.first.position - wantedAt).distance >= 0.5) {
        throw StateError(
            '$value is $at, expected (${wantedAt.dx}, ${wantedAt.dy})');
      }
    case 'expectTag':
      final id = _itemId(value as String);
      final wanted = step['color'] as String?;
      // One entry while the item is on the page; an item that's gone has no
      // tag, which isn't a gray one.
      List<int?> tags() => [
            for (final text in c.read(textProvider))
              if (text.id == id) text.tagColorValue,
            for (final image in c.read(placedImageProvider).images)
              if (image.id == id) image.tagColorValue,
          ];
      String name(int? color) => color == null
          ? 'gray'
          : (color & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
      try {
        await _waitFor(
          () => tags().isNotEmpty && name(tags().first) == (wanted ?? 'gray'),
          (step['seconds'] ?? 0) as num,
        );
      } on TimeoutException {
        throw StateError(
          tags().isEmpty
              ? '$value is not on the page'
              : "$value's tag is ${name(tags().first)}, not ${wanted ?? 'gray'}",
        );
      }
    case 'expectOpacity':
      int? opacity() => c
          .read(utilityProvider)
          .where((utility) => utility.id == value)
          .firstOrNull
          ?.customOpacityPercent;
      try {
        await _waitFor(
          () => opacity() == step['percent'],
          (step['seconds'] ?? 0) as num,
        );
      } on TimeoutException {
        throw StateError('$value is at ${opacity()}%, not ${step['percent']}%');
      }
      _log('OPACITY $value ${opacity()}%');
    case 'expectDead':
      final dead = c
          .read(agentProvider)
          .where((agent) => agent.state == AgentState.dead)
          .length;
      if (dead != value) throw StateError('$dead dead agents, expected $value');
    case 'expectLineups':
      try {
        await _waitFor(
          () => c.read(lineUpProvider).links.length == value,
          ((step['seconds'] ?? 0) as num).toInt(),
        );
      } on TimeoutException {
        throw StateError(
          '${c.read(lineUpProvider).links.length} lineups, expected $value',
        );
      }
    case 'expectImages':
      final imagesBy = DateTime.now().add(Duration(
          milliseconds: (((step['seconds'] ?? 0) as num) * 1000).round()));
      while (c.read(placedImageProvider).images.length != value &&
          DateTime.now().isBefore(imagesBy)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final images = c.read(placedImageProvider).images.length;
      final inLineups = [
        for (final link in c.read(lineUpProvider).links) ...link.images,
      ].length;
      if (images != value) {
        throw StateError('$images pictures, expected $value');
      }
      if (step['lineups'] case final int lineups when inLineups != lineups) {
        throw StateError('$inLineups lineup pictures, expected $lineups');
      }
    case 'probe':
      _log('PROBE $value ${_probe()}');
    case 'outboxWrites':
      if (value == true) {
        await Hive.openBox<dynamic>(HiveBoxNames.strategyOutboxBox);
      } else if (Hive.isBoxOpen(HiveBoxNames.strategyOutboxBox)) {
        await Hive.box<dynamic>(HiveBoxNames.strategyOutboxBox).close();
      }
    case 'dropOpenPage':
      final strategy = const LocalLibrary()
          .storedStrategy(c.read(strategyProvider).strategyId!)!;
      final pageId = c.read(strategyPageSessionProvider).activePageId;
      (await const LocalLibrary().changePages(
        strategy.copyWith(
          pages: [
            for (final page in strategy.pages)
              if (page.id != pageId) page,
          ],
        ),
      ))
          .orThrow();
    case 'texts':
      final seen = <String>[];
      void visit(Element element) {
        final widget = element.widget;
        if (widget is Text) {
          seen.add(widget.data ?? widget.textSpan?.toPlainText() ?? '');
        }
        element.visitChildElements(visit);
      }
      WidgetsBinding.instance.rootElement?.visitChildElements(visit);
      _log('TEXTS ${jsonEncode(seen)}');
    default:
      throw ArgumentError('no step called $name');
  }
}

final _marks = <String, Stopwatch>{};
final _pictureWatches = <Future<void>>[];

Future<void> _watchLibraryText(
  String text, {
  required bool gone,
  required String mark,
  required num seconds,
}) async {
  bool settled() =>
      libraryOnScreen().any((line) => line.contains('"$text"')) != gone;
  void fail(String why) {
    _failedSteps++;
    _log('FAIL "$text" $why');
  }

  if (settled()) {
    fail('was already ${gone ? 'gone from' : 'on'} the library screen '
        'before $mark');
    return;
  }
  final before = _marks[mark];
  final markBy = DateTime.now().add(const Duration(minutes: 2));
  while (identical(_marks[mark], before) && DateTime.now().isBefore(markBy)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  final since = _marks[mark];
  if (since == null || identical(since, before)) {
    fail('was watched for, but $mark never happened');
    return;
  }
  final patience = Duration(milliseconds: (seconds * 1000).round());
  while (since.elapsed < patience && !settled()) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  if (!settled()) {
    fail('never ${gone ? 'left' : 'reached'} the library on screen within '
        '$seconds s of $mark');
    return;
  }
  _log('TIMED $mark "$text" ${gone ? 'gone from' : 'on'} the library screen '
      '${since.elapsedMilliseconds} ms after the action');
}

/// Waits for a pasted picture to be drawn: the only image this large on
/// screen, whether in a dialog or on the canvas.
Future<void> _watchPicture(String mark, String? gone) async {
  bool drawn() =>
      _elementOrNull((w) => w is RawImage && (w.image?.width ?? 0) >= 500) !=
      null;

  bool left() {
    if (gone == null) return true;
    return _elementOrNull((w) => _isText(w, gone)) == null;
  }

  final deadline = DateTime.now().add(const Duration(seconds: 60));
  while (!(left() && drawn())) {
    if (DateTime.now().isAfter(deadline)) {
      _failedSteps++;
      _log('FAIL $mark: the picture was never drawn');
      return;
    }
    SchedulerBinding.instance.scheduleFrame();
    await SchedulerBinding.instance.endOfFrame;
  }
  _log('TIMED $mark drawn after ${_marks[mark]!.elapsedMilliseconds} ms');
}

var _watchingFrames = false;
var _framesSeen = 0;
var _gapsOver50 = 0;
var _worstFrameGap = Duration.zero;

/// Asks for frames without a pause and times each from its start to the end
/// of its raster, so a stall on either thread shows.
Future<void> _watchFrames() async {
  _framesSeen = 0;
  _gapsOver50 = 0;
  _worstFrameGap = Duration.zero;
  void note(List<ui.FrameTiming> timings) {
    for (final timing in timings) {
      final took = timing.totalSpan;
      _framesSeen++;
      if (took > _worstFrameGap) _worstFrameGap = took;
      if (took.inMilliseconds > 50) _gapsOver50++;
    }
  }

  SchedulerBinding.instance.addTimingsCallback(note);
  var last = Stopwatch()..start();
  while (_watchingFrames) {
    SchedulerBinding.instance.scheduleFrame();
    await SchedulerBinding.instance.endOfFrame;
    final gap = last.elapsed;
    last = Stopwatch()..start();
    if (gap > _worstFrameGap) _worstFrameGap = gap;
    if (gap.inMilliseconds > 50) _gapsOver50++;
  }
  SchedulerBinding.instance.removeTimingsCallback(note);
}

/// Every picture on the page and in its lineups, with the file it saved and
/// the box it draws in.
Future<void> _logImages(String tag) async {
  final c = appProviderContainer;
  final strategy = c.read(strategyProvider);
  Future<String> file(String id, String? extension) async {
    final saved = File(
      PlacedImageProvider.buildImageFilePath(
        (await PlacedImageProvider.getImageFolder(strategy.strategyId!)).path,
        id,
        extension ?? '',
      ),
    );
    return saved.existsSync() ? '${saved.lengthSync()} bytes' : 'no file';
  }

  for (final image in c.read(placedImageProvider).images) {
    final box = _elementOrNull((w) => w.key == ValueKey('entity-${image.id}'))
        ?.findRenderObject();
    _log(
      'IMAGE $tag id=${image.id} picture=${image.pictureId} '
      'ext=${image.fileExtension} aspect=${image.aspectRatio} '
      'scale=${image.scale} '
      'at=(${image.position.dx}, ${image.position.dy}) '
      'box=${box is RenderBox ? _size(box.size) : 'none'} '
      'file=${await file(image.pictureId, image.fileExtension)}',
    );
  }
  for (final link in c.read(lineUpProvider).links) {
    for (final image in link.images) {
      _log(
        'LINEUP-IMAGE $tag link=${link.id} id=${image.id} '
        'ext=${image.fileExtension} '
        'file=${await file(image.id, image.fileExtension)}',
      );
    }
  }
  for (final job in c.read(cloudMediaUploadQueueProvider).jobs) {
    _log(
      'JOB $tag ${job.assetPublicId} ${_jobPhase(job)} ${job.mimeType}',
    );
  }
}

String _jobPhase(CloudMediaUploadJob job) => switch (job.phase) {
      MediaWaitingToUpload() => 'waiting',
      MediaUploaded() => 'uploaded',
      MediaUploadFailed(:final attempts, :final why) =>
        'failed attempts=$attempts why=$why',
    };

Element? _elementOrNull(bool Function(Widget) test) {
  Element? found;
  void visit(Element element) {
    if (test(element.widget)) found = element;
    if (found == null) element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  return found;
}

Element _elementOf(bool Function(Widget) test) =>
    _elementOrNull(test) ?? (throw StateError('nothing on screen matches'));

/// The driver's name for item [id]: pictures are given theirs by the app.
String _itemId(String id) => id == 'lastImage'
    ? appProviderContainer.read(placedImageProvider).images.last.id
    : id;

/// Where the point [world] of the canvas, as drawn, is in the window.
Offset _canvasPointOnScreen(Offset world) => _canvasLayer()
    .localToGlobal(CoordinateSystem.instance.coordinateToScreen(world));

RenderBox _canvasLayer() => _renderOf<CanvasSelectionLayer>();

RenderBox _renderOf<T extends Widget>() {
  RenderBox? box;
  void visit(Element element) {
    if (element.widget is T) {
      box = element.findRenderObject() as RenderBox?;
      return;
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  return box ?? (throw StateError('no $T on screen'));
}

Size? _canvasSize() {
  Size? size;
  void visit(Element element) {
    if (element.widget is InteractiveMap) {
      final box = element.findRenderObject();
      if (box is RenderBox && box.hasSize) size = box.size;
      return;
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  return size;
}

String _size(Size? size) => size == null
    ? 'none'
    : '${size.width.toStringAsFixed(1)}x${size.height.toStringAsFixed(1)}';
