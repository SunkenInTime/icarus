import 'dart:io';

import 'package:icarus/services/app_error_reporter.dart';

Future<void> deletePartialVideo(File partial) async {
  try {
    await partial.delete();
  } on PathNotFoundException {
    return;
  } on Object catch (error, stackTrace) {
    AppErrorReporter.reportWarning(
      'Failed to delete a partial video file.',
      source: 'video_export:delete_partial',
      error: error,
      stackTrace: stackTrace,
    );
  }
}
