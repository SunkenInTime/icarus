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
// run.ps1 reads it beside the app's exit code.
//
// A step is one JSON object; the key that names it comes first. In any
// string, "{run}" becomes this run's id (ICARUS_DRIVE_RUN), so names and
// item ids are new each run: the server refuses an id it already holds.
// "{out}" becomes the run's output folder and "{here}" the script's own.
// A step with "optional": true that fails is logged and not counted.
import 'dart:async';
import 'dart:convert';
import 'dart:developer' show ServiceExtensionResponse, registerExtension;
import 'dart:math' as math;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart'
    show
        AlertDialog,
        ButtonStyleButton,
        Dialog,
        IconButton,
        InkResponse,
        Slider,
        TextField,
        Tooltip,
        showDialog;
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
import 'package:icarus/const/custom_icons.dart';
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
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/interrupted_placement.dart';
import 'package:icarus/widgets/map_door_layer.dart';
import 'package:icarus/widgets/draggable_widgets/caption_menu.dart';
import 'package:icarus/widgets/canvas_selection_layer.dart';
import 'package:icarus/widgets/draggable_widgets/placed_widget_builder.dart';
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
import 'package:icarus/widgets/map_theme_tile.dart';
import 'package:icarus/widgets/mouse_navigation.dart';
import 'package:icarus/widgets/numeric_drag_input.dart';
import 'package:icarus/widgets/context_menu_region.dart';
import 'package:icarus/widgets/folder_card.dart';
import 'package:icarus/widgets/selectable_icon_button.dart';
import 'package:icarus/widgets/sidebar_widgets/color_buttons.dart';
import 'package:icarus/widgets/strategy_tile/strategy_tile.dart';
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
import 'package:icarus/providers/welcome_tour_provider.dart';
import 'package:icarus/share/share_link_format.dart';
import 'package:icarus/strategy/strategy_import_export.dart';
import 'package:icarus/widgets/dialogs/create_lineup_dialog.dart';
import 'package:icarus/widgets/draggable_widgets/agents/agent_widget.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/local_library_view.dart';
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

export 'package:icarus/dev/drive/drive_guard.dart' show refuseUnsafeDriveBuild;

part 'compare.dart';
part 'controls.dart';
part 'drawn.dart';
part 'live.dart';
part 'pointer.dart';
part 'steps/editor_steps.dart';
part 'steps/expect_steps.dart';
part 'steps/fakes.dart';
part 'steps/input_sim.dart';
part 'steps/input_steps.dart';
part 'steps/log_steps.dart';
part 'steps/named_steps.dart';
part 'steps/store_steps.dart';
part 'steps/timing_steps.dart';
part 'steps/wait_steps.dart';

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
  unawaited(host.live ? _live(host) : _play(host));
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

/// Set by an error debug builds can log at sign-in. The sync status then keeps
/// what it said until it is worked out again.
var _syncMayBeOld = false;

void _noteOldSync(ProviderContainer c, DebugLogEntry entry) {
  if ('${entry.errorText}'.contains('_debugCurrentlyBuildingElement')) {
    _doubtSync(c);
  }
}

void _doubtSync(ProviderContainer c) {
  if (_syncMayBeOld) return;
  _syncMayBeOld = true;
  final until = <ProviderSubscription<Object?>>[];
  void settled(Object? _, Object? __) {
    _syncMayBeOld = false;
    for (final one in until) {
      one.close();
    }
  }

  // Opening a strategy works it out from what is true then.
  until
    ..add(c.listen<Object?>(strategyOpQueueProvider, settled))
    ..add(c.listen<Object?>(
      strategySaveStateProvider.select((state) => state.storeOwned != null),
      settled,
    ));
}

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
      _noteOldSync(c, entry);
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
  await _begin(host);
  try {
    for (final raw in steps) {
      if (!await _take(raw)) break;
    }
  } finally {
    _releaseHeldReads();
  }
  await _end();
  if (steps.any((step) => step is Map && step['exit'] != null)) host.quit(0);
}

void _releaseHeldReads() {
  if (!HeldReads.holding) return;
  final waiting = HeldReads.waiting;
  HeldReads.release();
  _log('CLOUDSTORE reads still held when the steps ended were released: '
      '$waiting waiting live results go in');
}

Future<void> _begin(DriveHost host) async {
  _log('RUN $_runId ${host.script} mode=${kReleaseMode ? 'release' : 'debug'}');
  _logReports(appProviderContainer);
  if (DriveHost.desktop) windowManager.addListener(_CloseAsked());
  _countLibraryBoxEvents();
  _log(await firstFrameLine(appProviderContainer));
}

/// Takes one step and checks what a user would notice after it. False means
/// the script ends here.
Future<bool> _take(Object? raw) async {
  if (raw is! Map<String, dynamic> || raw.isEmpty) {
    _failedSteps++;
    _log('FAIL not a step: ${jsonEncode(raw)}');
    return true;
  }
  final step = _expand(raw) as Map<String, dynamic>;
  if (step['exit'] != null) return false;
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
      _log('FAIL ${jsonEncode(step)}: $error @ ${_lines('$stack', 8, ' | ')}');
    }
  }
  try {
    await _checkItems();
  } catch (error) {
    _failedSteps++;
    _log('FAIL checking items: $error');
  }
  // Whoever steers a live session has inspect for this.
  if (!_host.live) _logScreensIfChanged('step $_steps');
  _logCloudStore(_cloudStore.drain(appProviderContainer));
  await _flush();
  return true;
}

/// The closing checks. They stop cloud sending and close the library store,
/// so nothing can be done in the app afterwards.
Future<void> _end() async {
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
  final waited = Stopwatch()..start();
  var misplaced = misplacedItems(appProviderContainer);
  while (misplaced.isNotEmpty &&
      SchedulerBinding.instance.hasScheduledFrame &&
      waited.elapsed < const Duration(seconds: 2)) {
    await _frames(1);
    misplaced = misplacedItems(appProviderContainer);
  }
  for (final line in misplaced) {
    if (_misplaced.add(line)) _log('MISPLACED $line');
  }
}

Future<PageTransitionState> _shot(String path) async {
  // Someone may have its path, as proof of what the app showed then.
  if (_host.live && await _host.exists(path)) {
    throw StateError('$path is there already, and a picture is never replaced: '
        'use another name');
  }
  await _frames();
  if (_looking case final looking?) {
    await _readLook((looking['before'] as Map?)?.cast());
  }
  final transition = appProviderContainer.read(transitionProvider);
  final view = RendererBinding.instance.renderViews.first;
  final layer =
      // The root layer is what the window shows.
      // ignore: invalid_use_of_protected_member
      view.debugLayer as OffsetLayer? ?? (view.layer as OffsetLayer);
  final image = await layer.toImage(
    Offset.zero & (view.size * view.flutterView.devicePixelRatio),
  );
  final png = image.toByteData(format: ui.ImageByteFormat.png);
  if ((_looking?['before'], _look) case (final Map before, final look?)) {
    look['change'] = await _changeSince(
        before.cast(), image, look['ages']! as List<List<Object?>>);
  }
  final bytes = await png;
  await _host.writeBytes(path, bytes!.buffer.asUint8List());
  return transition;
}

typedef _StepHandler = FutureOr<void> Function(
  ProviderContainer c,
  Map<String, dynamic> step,
  dynamic value,
  int nth,
);

final Map<String, _StepHandler> _stepHandlers = _buildStepHandlers();

Map<String, _StepHandler> _buildStepHandlers() {
  final all = <String, _StepHandler>{};
  for (final table in [
    _waitSteps,
    _inputSteps,
    _namedSteps,
    _editorSteps,
    _storeSteps,
    _expectSteps,
    _logSteps,
    _timingSteps,
  ]) {
    for (final entry in table.entries) {
      if (all.containsKey(entry.key)) {
        throw StateError('Duplicate driver step: ${entry.key}');
      }
      all[entry.key] = entry.value;
    }
  }
  return Map.unmodifiable(all);
}

Future<void> _run(Map<String, dynamic> step) async {
  final c = appProviderContainer;
  final name = step.keys.first;
  final value = step[name];
  final nth = (step['nth'] ?? 0) as int;
  if (!DriveHost.desktop && desktopOnlySteps.contains(name)) {
    throw StateError('$name runs only on desktop');
  }
  final handler = _stepHandlers[name];
  if (handler == null) {
    throw ArgumentError('no step called $name');
  }
  await handler(c, step, value, nth);
}
