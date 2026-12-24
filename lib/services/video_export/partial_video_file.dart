import 'dart:io';

import 'package:icarus/services/app_error_reporter.dart';

/// Deletes the half-written video a cancelled or failed export leaves beside
/// the user's file. Never throws: the export already has its outcome, so a
/// file that can't be deleted only goes in the error report.
Future<void> deletePartialVideo(File partial) async {
  try {
    await partial.delete();
  } on PathNotFoundException {
    // Nothing was written, or it is already gone.
  } on Object catch (error, stackTrace) {
    AppErrorReporter.reportWarning(
      'Failed to delete a partial video file.',
      source: 'video_export:delete_partial',
      error: error,
      stackTrace: stackTrace,
    );
  }
}
