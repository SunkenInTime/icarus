import 'dart:io';

import 'package:icarus/services/archive_manifest.dart';

typedef ExportProgress = void Function(int written, int total);

class ArchiveExportState {
  ArchiveExportState({
    required this.rootDirectory,
    required this.strategyCount,
    this.onProgress,
  }) {
    onProgress?.call(0, strategyCount);
  }

  final Directory rootDirectory;
  final int strategyCount;
  final ExportProgress? onProgress;
  final List<ArchiveFolderEntry> folders = [];
  final List<ArchiveStrategyEntry> strategies = [];

  void addStrategy(ArchiveStrategyEntry strategy) {
    strategies.add(strategy);
    onProgress?.call(strategies.length, strategyCount);
  }
}
