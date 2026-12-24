import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/domain/folder.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/services/cloud_work_sent.dart';
import 'package:icarus/services/progress_toast.dart';
import 'package:icarus/strategy/archive_export_state.dart';
import 'package:icarus/strategy/strategy_import_export.dart';
import 'package:path/path.dart' as path;
import 'package:toastification/toastification.dart';

final libraryExportProvider = Provider<LibraryExport>(LibraryExport.new);

class LibraryExport {
  LibraryExport(this._ref);

  final Ref _ref;
  var _running = false;

  Future<void> exportLibrary() => _run(
        _ref.read(l10nProvider).libraryExportProgress,
        (onProgress) => StrategyImportExportService(_ref)
            .exportLibrary(onProgress: onProgress),
      );

  Future<void> exportFolder(
    Folder folder, {
    required LibraryWorkspace store,
  }) =>
      _run(
        _ref.read(l10nProvider).folderExportProgress,
        (onProgress) => StrategyImportExportService(_ref)
            .exportFolder(folder, store: store, onProgress: onProgress),
      );

  Future<void> _run(
    String message,
    Future<String?> Function(ExportProgress onProgress) export,
  ) async {
    if (_running) return;
    _running = true;
    final l10n = _ref.read(l10nProvider);
    final notice = ValueNotifier(
      ProgressToastState(message: message, progress: null),
    );
    ToastificationItem? toast;
    try {
      final savedTo = await export((written, total) {
        notice.value = ProgressToastState(
          message: message,
          count: total == 0 ? null : l10n.exportProgressCount(written, total),
          progress: written < total ? written / total : null,
        );
        toast ??= showProgressToast(notice);
      });
      final shown = toast;
      if (savedTo == null || shown == null) return;
      notice.value = ProgressToastState(
        message: l10n.exportSaved(path.basename(savedTo)),
        progress: 1,
        isComplete: true,
      );
      _dismissOnceDrawn(shown, after: const Duration(seconds: 3));
    } catch (error) {
      if (toast case final shown?) {
        _dismissOnceDrawn(shown);
      }
      if (error is! CloudCopyDeclined) rethrow;
    } finally {
      _running = false;
    }
  }

  void _dismissOnceDrawn(
    ToastificationItem toast, {
    Duration after = Duration.zero,
  }) {
    WidgetsBinding.instance
      ..addPostFrameCallback(
        (_) => Timer(after, () => Settings.dismissToast(toast)),
      )
      ..scheduleFrame();
  }
}
