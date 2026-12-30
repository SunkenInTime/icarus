import 'package:flutter/foundation.dart';
import 'package:icarus/config/cloud_build_config.dart';
import 'package:icarus/dev/drive/drive_host.dart';
import 'package:icarus/startup/cloud_bootstrap.dart' show driveAuthUrl;
import 'package:icarus/startup/launch_refusal.dart';

const productionDeploymentName = 'basic-dove-69';

/// Stops a driver build before it opens a library or a connection it must
/// not touch. The launchers refuse production too, but a build made by hand
/// never passes through them.
Future<void> refuseUnsafeDriveBuild(CloudBuildConfig config) async {
  final why = whyDriveBuildIsUnsafe(
    environment: config.environment,
    convexUrl: config.deploymentUrl,
    authUrl: driveAuthUrl,
    staysUp: DriveHost.staysUp,
    debug: kDebugMode,
  );
  if (why != null) await refuseLaunch('Driver build did not start: $why');
}

/// [staysUp] is an app tool/drive/local.mjs keeps open between commands. It
/// may only ever talk to that launcher's own servers. An empty [authUrl]
/// means the real Supabase, which a preview run needs.
String? whyDriveBuildIsUnsafe({
  required String environment,
  required String convexUrl,
  required String authUrl,
  required bool staysUp,
  required bool debug,
}) {
  if (environment == 'production') {
    return 'it is built for the production environment.';
  }
  final host = Uri.parse(convexUrl).host.toLowerCase();
  if (host.split('.').first == productionDeploymentName) {
    return '$host is production.';
  }
  if (!staysUp) return null;
  if (!debug) return 'a local session needs a debug build.';
  if (host != '127.0.0.1') {
    return 'a local session needs a Convex server on 127.0.0.1, not $host.';
  }
  if (Uri.parse(authUrl).host != '127.0.0.1') {
    return 'a local session needs a sign-in server on 127.0.0.1.';
  }
  return null;
}
