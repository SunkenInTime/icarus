import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:hive_ce_flutter/adapters.dart';
import 'package:icarus/collab/convex_client.dart';
import 'package:icarus/collab/durable_cloud_media_outbox.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/config/cloud_build_config.dart';
import 'package:icarus/config/cloud_startup.dart';
import 'package:icarus/config/drive_build.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/dev/drive/drive_session.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/services/local_image_file.dart' show deviceHasImageFiles;
import 'package:icarus/startup/app_instance.dart';
import 'package:icarus/startup/strategy_outbox_files.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const cloudOutboxUnavailableReason =
    "Unsent cloud changes on this device couldn't be opened, so cloud sync "
    'is off for now. They are kept as they are. Your library on this device '
    'works as usual.';

const cloudClientsUnavailableReason =
    "Cloud sync couldn't start, so sign-in is unavailable. Your library on "
    'this device works as usual. Restart Icarus to try again.';

/// Brings up cloud sync: first the outboxes holding unsent cloud work, then
/// the Convex and Supabase clients. It never throws. The first step that
/// fails leaves the cloud unavailable for this run and the later steps unrun,
/// so a failure here can never keep anyone from the library on this device.
Future<CloudStartup> startCloud({
  required Future<void> Function() openOutboxes,
  required Future<void> Function() initializeClients,
}) async {
  try {
    await openOutboxes();
  } catch (error, stackTrace) {
    return _unavailable(cloudOutboxUnavailableReason, error, stackTrace);
  }
  try {
    await initializeClients();
  } catch (error, stackTrace) {
    return _unavailable(cloudClientsUnavailableReason, error, stackTrace);
  }
  return CloudStartup.ready;
}

CloudStartup _unavailable(String reason, Object error, StackTrace stackTrace) {
  AppErrorReporter.reportError(
    reason,
    error: error,
    stackTrace: stackTrace,
    source: 'startCloud',
    // Nothing is on screen yet; the app tells the user once it is.
    promptUser: false,
  );
  return CloudStartup.unavailable(reason);
}

/// Opens the boxes that hold unsent cloud work. Hive's crash recovery stays
/// on: a crash in the middle of a write leaves a torn last frame, and
/// recovery trims only that write, which never completed and was never
/// reported saved. Turning it off would leave cloud sync off after any such
/// crash, with no way back.
Future<StrategyOutboxOnDisk> openCloudOutboxes({String? hiveDirectory}) async {
  final strategyOutbox = hiveDirectory == null
      ? const OldWorkMayBeOnDisk()
      : strategyOutboxOnDisk(hiveDirectory);
  if (strategyOutbox is OldWorkMayBeOnDisk) {
    await Hive.openBox<dynamic>(HiveBoxNames.strategyOutboxBox);
    await prepareDurableStrategyOutbox();
  }
  await Hive.openBox<dynamic>(HiveBoxNames.cloudMediaOutboxBox);
  await prepareDurableCloudMediaOutbox();
  // Moves to the cloud that have not finished (see MoveToCloudNotifier).
  await Hive.openBox<dynamic>(HiveBoxNames.cloudMovesBox);
  // Replay captures not yet saved to the cloud (see ReplayCaptureQueue).
  await Hive.openBox<String>(HiveBoxNames.replayCapturesBox);
  if (!deviceHasImageFiles) {
    await Hive.openBox<dynamic>(HiveBoxNames.pendingMediaBytesBox);
  }
  await openCloudStrategyCopy();
  return strategyOutbox;
}

/// Opens the copy of cloud strategies kept on this computer for reading
/// offline (see CloudStrategyCopyStore). Never throws: the copy is a cache,
/// so one that won't open is deleted and started again, and if that fails
/// too the run goes without one. Web keeps none.
Future<void> openCloudStrategyCopy() async {
  if (kIsWeb) return;
  const name = HiveBoxNames.cloudStrategyCopyBox;
  try {
    await Hive.openBox<String>(name);
    return;
  } catch (error, stackTrace) {
    AppErrorReporter.reportWarning(
      "The offline copy of cloud strategies couldn't be opened; starting it "
      'again.',
      source: 'openCloudStrategyCopy',
      error: error,
      stackTrace: stackTrace,
    );
  }
  try {
    await Hive.deleteBoxFromDisk(name);
    await Hive.openBox<String>(name);
  } catch (error, stackTrace) {
    AppErrorReporter.reportWarning(
      'Cloud strategies will not be kept for offline use in this run.',
      source: 'openCloudStrategyCopy',
      error: error,
      stackTrace: stackTrace,
    );
  }
}

FlutterAuthClientOptions authOptionsFor(
  AppInstance instance, {
  required bool driveBuild,
}) =>
    FlutterAuthClientOptions(
      detectSessionInUri: false,
      localStorage: driveBuild && !kIsWeb
          ? DriveSessionStorage()
          : sessionStorageOf(instance),
      pkceAsyncStorage: authFlowStorageOf(instance),
    );

/// The stand-in sign-in server of tool/drive/local.mjs. Only a driver build
/// reads it.
const _driveAuthUrl = String.fromEnvironment('ICARUS_DRIVE_AUTH_URL');

Future<void> initializeCloudClients(CloudBuildConfig config) async {
  await ConvexClient.initialize(
    ConvexConfig(
      deploymentUrl: config.deploymentUrl,
      clientId: config.clientId,
      operationTimeout: const Duration(seconds: 30),
      healthCheckQuery: defaultConvexHealthCheckQuery,
      stamped: true,
    ),
  );

  await Supabase.initialize(
    url: driveBuild && _driveAuthUrl != ''
        ? _driveAuthUrl
        : 'https://gjdirtrtgnawqoruavqn.supabase.co',
    anonKey: 'sb_publishable_6M0VCSZCvRFrcgNANWPVWw_U06T_rUo',
    authOptions: authOptionsFor(appInstance, driveBuild: driveBuild),
  );
}
