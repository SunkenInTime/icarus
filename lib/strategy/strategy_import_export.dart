import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/strategy/export_strategy_reads.dart';
import 'package:icarus/strategy/export_zip.dart';
import 'package:icarus/strategy/local_library_view.dart';
import 'package:icarus/collab/cloud_library_models.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_client.dart' show isConvexServerFailure;
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/folder_icons.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/sort_index_order.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/migrations/hidden_folder_repair.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/favorite_agents_provider.dart';
import 'package:icarus/providers/folder_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/cloud_media_cache_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/move_to_cloud_provider.dart';
import 'package:icarus/providers/color_library_provider.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/text_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/services/archive_manifest.dart';
import 'package:icarus/services/cloud_work_sent.dart';
import 'package:icarus/services/export_save_path.dart';
import 'package:icarus/strategy/strategy_migrator.dart';
import 'package:icarus/services/image_file_name.dart';
import 'package:icarus/providers/share_link_provider.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:icarus/services/strategy_folders.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:uuid/uuid.dart';

String sanitizeStrategyFileName(String input) {
  final sanitized = input.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
  return sanitized.isEmpty ? 'untitled' : sanitized;
}

String buildLibraryBackupFileName(DateTime timestamp) {
  String twoDigit(int value) => value.toString().padLeft(2, '0');
  return 'icarus-library-backup-'
      '${timestamp.year}-${twoDigit(timestamp.month)}-${twoDigit(timestamp.day)}_'
      '${twoDigit(timestamp.hour)}-${twoDigit(timestamp.minute)}-${twoDigit(timestamp.second)}.zip';
}

typedef CloudStrategyExporter = Future<bool> Function(String strategyId);

final cloudStrategyExporterProvider = Provider<CloudStrategyExporter>(
  (ref) => StrategyImportExportService(ref).exportCloudStrategy,
);

/// An export that holds cloud work stopped before writing anything: a
/// backup missing part of the library must never look complete.
class LibraryExportIncomplete implements Exception {
  /// The cloud gave no answer: offline, a timeout, a dropped connection.
  LibraryExportIncomplete.cloudUnreadable(AppLocalizations l10n, {this.cause})
      : userMessage = l10n.importExportCloudUnreadable;

  /// The cloud answered, but not with a library this build can read.
  LibraryExportIncomplete.cloudFailed(AppLocalizations l10n, {this.cause})
      : userMessage = l10n.importExportCloudFailed;

  LibraryExportIncomplete.cloudStrategyUnreadable(
    AppLocalizations l10n,
    String name, {
    this.cause,
  }) : userMessage = l10n.importExportLocalUnreadable(name);

  LibraryExportIncomplete.cloudImageMissing(
    AppLocalizations l10n,
    String name, {
    this.cause,
  }) : userMessage = l10n.importExportCloudImageMissing(name);

  LibraryExportIncomplete.cloudNotSynced(AppLocalizations l10n)
      : userMessage = l10n.importExportCloudNotSynced,
        cause = null;

  /// Saved cloud work on this device could not be read, so no strategy can
  /// be shown to have none waiting.
  LibraryExportIncomplete.cloudWorkUnreadable(AppLocalizations l10n)
      : userMessage = l10n.importExportCloudWorkUnreadable,
        cause = null;

  LibraryExportIncomplete.cloudChanged(AppLocalizations l10n, {this.cause})
      : userMessage = l10n.importExportCloudChanged;

  LibraryExportIncomplete.localUnreadable(AppLocalizations l10n, String name)
      : userMessage = l10n.importExportLocalUnreadable(name),
        cause = null;

  LibraryExportIncomplete.unreadableDrawing(
    AppLocalizations l10n,
    UnreadableDrawing this.cause,
  ) : userMessage = l10n.importExportUnreadableDrawing(
          cause.strategyName,
          cause.pageName,
        );

  final String userMessage;
  final Object? cause;

  @override
  String toString() => 'LibraryExportIncomplete($userMessage, cause: $cause)';
}

class _ImagesNotCached implements Exception {
  const _ImagesNotCached();

  @override
  String toString() => 'Unable to cache all remote images for export.';
}

class NewerVersionImportException implements Exception {
  const NewerVersionImportException({
    required this.importedVersion,
    required this.currentVersion,
  });

  final int importedVersion;
  final int currentVersion;

  static String userMessage(AppLocalizations l10n) =>
      l10n.importExportNewerVersion;

  @override
  String toString() {
    return 'NewerVersionImportException('
        'importedVersion: $importedVersion, '
        'currentVersion: $currentVersion'
        ')';
  }
}

enum ImportIssueCode {
  newerVersion,
  invalidStrategy,
  unreadableDrawing,
  invalidArchiveMetadata,
  unsupportedFile,
  ioError,
}

class ImportIssue {
  const ImportIssue({
    required this.path,
    required this.code,
    this.unreadableDrawing,
  });

  ImportIssue.strategyNotImported(this.path, Object error)
      : code = error is UnreadableDrawing
            ? ImportIssueCode.unreadableDrawing
            : ImportIssueCode.invalidStrategy,
        unreadableDrawing = error is UnreadableDrawing ? error : null;

  final String path;
  final ImportIssueCode code;
  final UnreadableDrawing? unreadableDrawing;
}

class ImportBatchResult {
  const ImportBatchResult({
    required this.strategiesImported,
    required this.foldersCreated,
    this.themeProfilesImported = 0,
    this.globalStateRestored = false,
    required this.issues,
  });

  const ImportBatchResult.empty()
      : strategiesImported = 0,
        foldersCreated = 0,
        themeProfilesImported = 0,
        globalStateRestored = false,
        issues = const [];

  final int strategiesImported;
  final int foldersCreated;
  final int themeProfilesImported;
  final bool globalStateRestored;
  final List<ImportIssue> issues;

  bool get hasImports =>
      strategiesImported > 0 ||
      foldersCreated > 0 ||
      themeProfilesImported > 0 ||
      globalStateRestored;

  ImportBatchResult merge(ImportBatchResult other) {
    return ImportBatchResult(
      strategiesImported: strategiesImported + other.strategiesImported,
      foldersCreated: foldersCreated + other.foldersCreated,
      themeProfilesImported:
          themeProfilesImported + other.themeProfilesImported,
      globalStateRestored: globalStateRestored || other.globalStateRestored,
      issues: [...issues, ...other.issues],
    );
  }
}

/// Adds up an import's results one entry at a time. A loop of
/// [ImportBatchResult.merge] copies every issue so far on each entry, which
/// takes seconds for a folder of thousands of skipped files.
class _ImportBatchTotal {
  int _strategiesImported = 0;
  int _foldersCreated = 0;
  int _themeProfilesImported = 0;
  bool _globalStateRestored = false;
  final List<ImportIssue> _issues = [];

  void add(ImportBatchResult result) {
    _strategiesImported += result.strategiesImported;
    _foldersCreated += result.foldersCreated;
    _themeProfilesImported += result.themeProfilesImported;
    _globalStateRestored = _globalStateRestored || result.globalStateRestored;
    _issues.addAll(result.issues);
  }

  ImportBatchResult get result => ImportBatchResult(
        strategiesImported: _strategiesImported,
        foldersCreated: _foldersCreated,
        themeProfilesImported: _themeProfilesImported,
        globalStateRestored: _globalStateRestored,
        issues: _issues,
      );
}

/// What a file is by its contents, whatever it is named.
enum _ImportFileKind {
  /// An .ica: the strategy's JSON, alone (the oldest files) or zipped with
  /// its images.
  strategy,

  /// A zip of .ica files: a backup, an exported folder, or one a user made.
  archive,
  unknown,
}

class _ImportEntityListing {
  const _ImportEntityListing({
    required this.entities,
    required this.issues,
  });

  final List<FileSystemEntity> entities;
  final List<ImportIssue> issues;
}

class _ArchiveExportState {
  _ArchiveExportState({
    required this.rootDirectory,
  });

  final Directory rootDirectory;
  final List<ArchiveFolderEntry> folders = [];
  final List<ArchiveStrategyEntry> strategies = [];
}

/// A strategy where an export places it. [name] is empty where the store
/// names it only once the strategy itself is read.
typedef _ExportStrategy = ({String id, String name, String? folderId});

/// One store's folders and strategies as an export walks them, sorted by
/// name, and how that store writes a strategy out as an .ica file.
class _ExportLibrary {
  _ExportLibrary({
    required Iterable<Folder> folders,
    required Iterable<_ExportStrategy> strategies,
    required this.writeStrategy,
  })  : _folders = folders.toList()
          ..sort((a, b) => _byNameThenId(a.name, a.id, b.name, b.id)),
        _strategies = strategies.toList()
          ..sort((a, b) => _byNameThenId(a.name, a.id, b.name, b.id));

  final List<Folder> _folders;
  final List<_ExportStrategy> _strategies;

  /// Writes the strategy into the directory as an .ica file and returns the
  /// file's path and the strategy's name.
  final Future<({String path, String name})> Function(
    _ExportStrategy strategy,
    Directory directory,
  ) writeStrategy;

  Folder? folder(String id) => _folders.where((f) => f.id == id).firstOrNull;

  /// The folders directly in [parentId]; null is the top level.
  List<Folder> foldersIn(String? parentId) =>
      _folders.where((f) => f.parentID == parentId).toList(growable: false);

  /// The strategies directly in [folderId]; null is the top level.
  List<_ExportStrategy> strategiesIn(String? folderId) =>
      _strategies.where((s) => s.folderId == folderId).toList(growable: false);

  static int _byNameThenId(String aName, String aId, String bName, String bId) {
    final nameCompare = aName.compareTo(bName);
    return nameCompare != 0 ? nameCompare : aId.compareTo(bId);
  }
}

class _ManifestImportData {
  const _ManifestImportData({
    required this.rootDirectory,
    required this.manifestFile,
    required this.manifest,
  });

  final Directory rootDirectory;
  final File manifestFile;
  final ArchiveManifest manifest;
}

class _GlobalImportResult {
  const _GlobalImportResult({
    required this.themeProfilesImported,
    required this.globalStateRestored,
    required this.profileIdRemap,
  });

  final int themeProfilesImported;
  final bool globalStateRestored;
  final Map<String, String> profileIdRemap;
}

class _ZipManifestData {
  const _ZipManifestData({
    required this.manifest,
    required this.rootPrefix,
    required this.filesByPath,
    required this.manifestArchivePath,
  });

  final ArchiveManifest manifest;
  final String rootPrefix;
  final Map<String, ArchiveFile> filesByPath;
  final String manifestArchivePath;
}

class StrategyImportExportService {
  StrategyImportExportService(this.ref);

  final dynamic ref;

  /// The folders and strategies an import saved at the local top level, in
  /// the order they were saved.
  final _savedAtTopLevel = <({String id, bool isFolder})>[];

  void _reportImportFailure(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    required String source,
  }) {
    AppErrorReporter.reportError(
      message,
      error: error,
      stackTrace: stackTrace,
      source: source,
      promptUser: false,
    );
  }

  Future<ImportBatchResult> loadFromFilePath(String filePath) => _importFile(
        file: XFile(filePath),
        targetFolderId: null,
      );

  /// Import .ica and Import Backup. The dialog lists every file: an export
  /// that lost its extension is invisible to a filter on .ica or .zip, and
  /// [_importFile] goes by what a file holds.
  Future<ImportBatchResult> importFromFilePicker() async {
    final targetFolderId = _localFolderOnScreen();
    final cloudFolderId = _cloudFolderOnScreen();
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: false,
      type: FileType.any,
    );
    final filePath = result?.files.singleOrNull?.path;
    if (filePath == null || filePath.isEmpty) {
      return const ImportBatchResult.empty();
    }

    return _importFile(
      file: XFile(filePath),
      targetFolderId: targetFolderId,
      cloudFolderId: cloudFolderId,
    );
  }

  Future<ImportBatchResult> loadFromFileDrop(List<XFile> files) async {
    final targetFolderId = _localFolderOnScreen();
    final total = _ImportBatchTotal();

    for (final file in files) {
      total.add(
        await _importDroppedItem(
          file: file,
          targetFolderId: targetFolderId,
        ),
      );
    }

    return total.result;
  }

  /// Where an import lands: the local folder on screen, or the top level when
  /// the screen shows the top level or a cloud folder.
  String? _localFolderOnScreen() =>
      ref.read(libraryWorkspaceProvider) == LibraryWorkspace.local
          ? ref.read(folderProvider)
          : null;

  /// The cloud folder on screen, or null at the top level or in the local
  /// store.
  String? _cloudFolderOnScreen() =>
      ref.read(libraryWorkspaceProvider) == LibraryWorkspace.cloud
          ? ref.read(folderProvider)
          : null;

  Future<Directory> getTempDirectory(String strategyID) async {
    String tempDirectoryPath;
    try {
      tempDirectoryPath = (await getTemporaryDirectory()).path;
    } on MissingPluginException {
      tempDirectoryPath = Directory.systemTemp.path;
    } on MissingPlatformDirectoryException {
      tempDirectoryPath = Directory.systemTemp.path;
    }

    return Directory(
      strategyFolderPath(
        path.join(tempDirectoryPath, 'xyz_icarus_strats'),
        strategyID,
      ),
    ).create(recursive: true);
  }

  Future<void> cleanUpTempDirectory(String strategyID) async {
    final tempDirectory = await getTempDirectory(strategyID);
    await tempDirectory.delete(recursive: true);
  }

  Future<Directory> _getApplicationSupportDirectoryOrSystemTemp() async {
    try {
      return await strategyFoldersRoot();
    } on MissingPluginException {
      return Directory.systemTemp;
    } on MissingPlatformDirectoryException {
      return Directory.systemTemp;
    }
  }

  Future<void> _extractArchiveEntriesToDisk({
    required Archive archive,
    required Directory destination,
  }) async {
    final destinationPath = path.normalize(destination.path);

    for (final entry in archive) {
      final normalizedName = normalizeArchivePath(entry.name);
      if (normalizedName.isEmpty) {
        continue;
      }
      if (path.isAbsolute(normalizedName)) {
        continue;
      }

      final segments = path.posix.split(normalizedName);
      if (segments.any((segment) => segment == '..')) {
        continue;
      }

      final targetPath = path.joinAll([
        destinationPath,
        ...segments,
      ]);
      final normalizedTargetPath = path.normalize(targetPath);
      final isWithinDestination =
          path.isWithin(destinationPath, normalizedTargetPath) ||
              normalizedTargetPath == destinationPath;
      if (!isWithinDestination) {
        continue;
      }

      if (entry.isFile) {
        final targetFile = File(normalizedTargetPath);
        await targetFile.parent.create(recursive: true);
        await targetFile.writeAsBytes(entry.content as List<int>);
      } else {
        await Directory(normalizedTargetPath).create(recursive: true);
      }
    }
  }

  Future<bool> isZipFile(File file) async {
    final raf = file.openSync(mode: FileMode.read);
    final header = raf.readSync(4);
    await raf.close();

    return header.length == 4 &&
        header[0] == 0x50 &&
        header[1] == 0x4B &&
        header[2] == 0x03 &&
        header[3] == 0x04;
  }

  /// Reads what [file] is from its contents. An export that lost its
  /// extension is still an .ica, and an .ica is a zip, so neither a name nor a
  /// zip header tells a strategy from a backup. A file named .ica that can't
  /// be recognised goes to the strategy import, which says what's wrong with
  /// it.
  Future<_ImportFileKind> _importFileKind(File file) async {
    final unrecognised = path.extension(file.path).toLowerCase() == '.ica'
        ? _ImportFileKind.strategy
        : _ImportFileKind.unknown;
    try {
      if (await isZipFile(file)) {
        final archive = ZipDecoder().decodeBytes(await file.readAsBytes());
        return _zipImportKind(archive) ?? unrecognised;
      }

      // The first bytes rule out most files without reading all of them; a
      // folder can hold thousands of files that are neither.
      final head = await file.openRead(0, 64).expand((bytes) => bytes).toList();
      if (String.fromCharCodes(head).trimLeft().startsWith('{') &&
          _isStrategyJson(await file.readAsBytes())) {
        return _ImportFileKind.strategy;
      }
    } catch (_) {
      // Unreadable, truncated or not really a zip.
    }
    return unrecognised;
  }

  _ImportFileKind? _zipImportKind(Archive archive) {
    final files = archive.where((entry) => entry.isFile);

    // Before the manifest: a strategy saved as "icarus-metadata" holds a file
    // of that name. Where and how [_importStrategyFile] looks for its JSON.
    final isStrategy = files.any((entry) {
      final name = normalizeArchivePath(entry.name);
      return !name.contains('/') &&
          path.extension(name) == '.json' &&
          _isStrategyJson(_archiveFileBytes(entry));
    });
    if (isStrategy) return _ImportFileKind.strategy;

    final names = files.map((entry) => normalizeArchivePath(entry.name));
    final holdsArchiveFile = names.any((name) {
      final baseName = path.posix.basename(name);
      return baseName == archiveMetadataFileName ||
          (!_shouldIgnoreImportedEntityName(baseName) &&
              path.extension(baseName).toLowerCase() == '.ica');
    });
    return holdsArchiveFile ? _ImportFileKind.archive : null;
  }

  /// The one thing [_importStrategyFile] can't do without is the map. A
  /// strategy from a newer Icarus may not hold one where this version looks,
  /// so its version number says what it is, and the import asks for the
  /// update.
  bool _isStrategyJson(List<int> bytes) {
    try {
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! Map<String, dynamic>) return false;
      final version = int.tryParse('${json['versionNumber']}');
      return json.containsKey('mapData') ||
          (version != null && version > Settings.versionNumber);
    } on FormatException {
      return false;
    }
  }

  /// Imports [file] as what it is. Throws when a strategy fails to import;
  /// a file that is neither a strategy nor an archive creates nothing and
  /// comes back as an issue.
  ///
  /// With a [cloudFolderId], what the import saves at the local top level
  /// goes on to that cloud folder the way a drag onto the folder moves it.
  /// What can't move stays in the local library, and the move says so.
  Future<ImportBatchResult> _importFile({
    required XFile file,
    required String? targetFolderId,
    String? cloudFolderId,
  }) async {
    final localFile = File(file.path);
    _savedAtTopLevel.clear();
    final ImportBatchResult result;
    switch (await _importFileKind(localFile)) {
      case _ImportFileKind.strategy:
        try {
          await _importStrategyFile(
            file: file,
            targetFolderId: targetFolderId,
          );
        } on UnreadableDrawing catch (error) {
          return ImportBatchResult(
            strategiesImported: 0,
            foldersCreated: 0,
            issues: [ImportIssue.strategyNotImported(file.path, error)],
          );
        }
        result = const ImportBatchResult(
          strategiesImported: 1,
          foldersCreated: 0,
          issues: [],
        );
      case _ImportFileKind.archive:
        result = await _importZipArchive(
          zipFile: localFile,
          parentFolderId: targetFolderId,
        );
      case _ImportFileKind.unknown:
        return ImportBatchResult(
          strategiesImported: 0,
          foldersCreated: 0,
          issues: [
            ImportIssue(
              path: file.path,
              code: ImportIssueCode.unsupportedFile,
            ),
          ],
        );
    }
    if (cloudFolderId != null) {
      await ref.read(moveToCloudProvider.notifier).moveImported(
            _importedName(file.name),
            [..._savedAtTopLevel],
            cloudFolderId: cloudFolderId,
          );
    }
    return result;
  }

  /// The name a file gives what's imported from it. Only an extension Icarus
  /// reads comes off: "Bind v1.2" with its .ica lost is not named "Bind v1".
  String _importedName(String fileName) {
    const extensions = {'.ica', '.json', '.zip'};
    return extensions.contains(path.extension(fileName).toLowerCase())
        ? path.basenameWithoutExtension(fileName)
        : path.basename(fileName);
  }

  Future<ImportBatchResult> _importDroppedItem({
    required XFile file,
    required String? targetFolderId,
  }) async {
    if (file.path.isEmpty) {
      return const ImportBatchResult(
        strategiesImported: 0,
        foldersCreated: 0,
        themeProfilesImported: 0,
        globalStateRestored: false,
        issues: [
          ImportIssue(path: '', code: ImportIssueCode.ioError),
        ],
      );
    }

    try {
      final entityType =
          await FileSystemEntity.type(file.path, followLinks: false);
      switch (entityType) {
        case FileSystemEntityType.directory:
          return await _importDirectoryTree(
            sourceDir: Directory(file.path),
            parentFolderId: targetFolderId,
          );
        case FileSystemEntityType.file:
          return await _importFile(
            file: file,
            targetFolderId: targetFolderId,
          );
        case FileSystemEntityType.notFound:
        case FileSystemEntityType.link:
        case FileSystemEntityType.unixDomainSock:
        case FileSystemEntityType.pipe:
        default:
          return ImportBatchResult(
            strategiesImported: 0,
            foldersCreated: 0,
            themeProfilesImported: 0,
            globalStateRestored: false,
            issues: [
              ImportIssue(
                path: file.path,
                code: ImportIssueCode.ioError,
              ),
            ],
          );
      }
    } on NewerVersionImportException {
      return ImportBatchResult(
        strategiesImported: 0,
        foldersCreated: 0,
        themeProfilesImported: 0,
        globalStateRestored: false,
        issues: [
          ImportIssue(
            path: file.path,
            code: ImportIssueCode.newerVersion,
          ),
        ],
      );
    } catch (error, stackTrace) {
      _reportImportFailure(
        'Failed to import dropped item ${file.path}.',
        error: error,
        stackTrace: stackTrace,
        source: 'StrategyImportExportService._importDroppedItem',
      );
      return ImportBatchResult(
        strategiesImported: 0,
        foldersCreated: 0,
        themeProfilesImported: 0,
        globalStateRestored: false,
        issues: [
          ImportIssue(
            path: file.path,
            code: ImportIssueCode.ioError,
          ),
        ],
      );
    }
  }

  /// Imports write to the local library, folders like strategies, and under
  /// exactly [parentFolderId] (null is the top level). The store and folder
  /// on screen don't choose: signed in, My Library opens on the cloud store,
  /// and a backup's top-level folders belong beside its top-level strategies.
  Future<Folder> _createImportedFolder({
    required String name,
    required String? parentFolderId,
    int? iconId,
    FolderColor color = FolderColor.generic,
    Color? customColor,
  }) async {
    final folder = Folder(
      iconId: iconId ??
          FolderIconRegistry.idForLegacyIconData(Icons.drive_folder_upload),
      name: name,
      id: const Uuid().v4(),
      dateCreated: DateTime.now(),
      parentID: parentFolderId,
      customColor: customColor,
      color: color,
    );
    (await const LocalLibrary().addFolder(folder)).orThrow();
    if (parentFolderId == null) {
      _savedAtTopLevel.add((id: folder.id, isFolder: true));
    }
    return folder;
  }

  List<FileSystemEntity> _sortedImportEntities(
    Iterable<FileSystemEntity> entities,
  ) {
    final filtered = entities.where((entity) {
      final basename = path.basename(entity.path);
      return !_shouldIgnoreImportedEntityName(basename);
    }).toList();
    filtered.sort((a, b) => a.path.compareTo(b.path));
    return filtered;
  }

  bool _shouldIgnoreImportedEntityName(String name) {
    return name.isEmpty ||
        name == '__MACOSX' ||
        name == '.DS_Store' ||
        name == archiveMetadataFileName ||
        name.startsWith('._');
  }

  Future<_ImportEntityListing> _listImportEntities(Directory directory) async {
    final issues = <ImportIssue>[];
    try {
      final entities = directory.listSync(followLinks: false);
      return _ImportEntityListing(
        entities: _sortedImportEntities(entities),
        issues: issues,
      );
    } on FileSystemException catch (error, stackTrace) {
      final errorPath = _resolveImportErrorPath(error, directory.path);
      _reportImportFailure(
        'Failed to list import directory $errorPath.',
        error: error,
        stackTrace: stackTrace,
        source: 'StrategyImportExportService._listImportEntities',
      );
      issues.add(
        ImportIssue(
          path: errorPath,
          code: ImportIssueCode.ioError,
        ),
      );
    }

    return _ImportEntityListing(
      entities: const [],
      issues: issues,
    );
  }

  String _resolveImportErrorPath(Object error, String fallbackPath) {
    if (error is FileSystemException) {
      return error.path ?? fallbackPath;
    }
    return fallbackPath;
  }

  Future<ImportBatchResult> _importEntitiesIntoFolder({
    required Iterable<FileSystemEntity> entities,
    required String parentFolderId,
  }) async {
    final total = _ImportBatchTotal();
    final sortedEntities = _sortedImportEntities(entities);

    for (final entity in sortedEntities) {
      if (entity is Directory) {
        total.add(
          await _importDirectoryTree(
            sourceDir: entity,
            parentFolderId: parentFolderId,
          ),
        );
        continue;
      }

      if (entity is File &&
          await _importFileKind(entity) == _ImportFileKind.strategy) {
        try {
          await _importStrategyFile(
            file: XFile(entity.path),
            targetFolderId: parentFolderId,
          );
          total.add(
            const ImportBatchResult(
              strategiesImported: 1,
              foldersCreated: 0,
              themeProfilesImported: 0,
              globalStateRestored: false,
              issues: [],
            ),
          );
        } on NewerVersionImportException {
          total.add(
            ImportBatchResult(
              strategiesImported: 0,
              foldersCreated: 0,
              themeProfilesImported: 0,
              globalStateRestored: false,
              issues: [
                ImportIssue(
                  path: entity.path,
                  code: ImportIssueCode.newerVersion,
                ),
              ],
            ),
          );
        } catch (error, stackTrace) {
          _reportImportFailure(
            'Failed to import strategy file ${entity.path}.',
            error: error,
            stackTrace: stackTrace,
            source: 'StrategyImportExportService._importEntitiesIntoFolder',
          );
          total.add(
            ImportBatchResult(
              strategiesImported: 0,
              foldersCreated: 0,
              themeProfilesImported: 0,
              globalStateRestored: false,
              issues: [
                ImportIssue.strategyNotImported(entity.path, error),
              ],
            ),
          );
        }
        continue;
      }

      total.add(
        ImportBatchResult(
          strategiesImported: 0,
          foldersCreated: 0,
          themeProfilesImported: 0,
          globalStateRestored: false,
          issues: [
            ImportIssue(
              path: entity.path,
              code: ImportIssueCode.unsupportedFile,
            ),
          ],
        ),
      );
    }

    return total.result;
  }

  Future<ImportBatchResult> _importDirectoryTree({
    required Directory sourceDir,
    required String? parentFolderId,
  }) async {
    final manifestFile =
        File(path.join(sourceDir.path, archiveMetadataFileName));
    _ManifestImportData? manifestData;
    if (await manifestFile.exists()) {
      try {
        manifestData = await _loadManifestIfPresent(sourceDir);
        if (manifestData != null) {
          _validateArchiveManifest(manifestData);
        }
      } on NewerVersionImportException {
        return _newerArchive(manifestFile.path);
      } catch (error, stackTrace) {
        _reportImportFailure(
          'Failed to import manifest archive from ${sourceDir.path}.',
          error: error,
          stackTrace: stackTrace,
          source: 'StrategyImportExportService._importDirectoryTree',
        );
        return ImportBatchResult(
          strategiesImported: 0,
          foldersCreated: 0,
          themeProfilesImported: 0,
          globalStateRestored: false,
          issues: [
            ImportIssue(
              path: manifestFile.path,
              code: ImportIssueCode.invalidArchiveMetadata,
            ),
          ],
        ).merge(
          await _importDirectoryTreeLegacy(
            sourceDir: sourceDir,
            parentFolderId: parentFolderId,
          ),
        );
      }
    }

    if (manifestData != null) {
      return _importManifestArchive(
        manifestData: manifestData,
        parentFolderId: parentFolderId,
      );
    }

    return _importDirectoryTreeLegacy(
      sourceDir: sourceDir,
      parentFolderId: parentFolderId,
    );
  }

  Future<ImportBatchResult> _importDirectoryTreeLegacy({
    required Directory sourceDir,
    required String? parentFolderId,
  }) async {
    final importedFolder = await _createImportedFolder(
      name: path.basename(sourceDir.path),
      parentFolderId: parentFolderId,
    );

    final listing = await _listImportEntities(sourceDir);
    final contents = ImportBatchResult(
      strategiesImported: 0,
      foldersCreated: 0,
      themeProfilesImported: 0,
      globalStateRestored: false,
      issues: listing.issues,
    ).merge(
      await _importEntitiesIntoFolder(
        entities: listing.entities,
        parentFolderId: importedFolder.id,
      ),
    );

    return _keepImportedFolder(importedFolder, contents);
  }

  /// [folder], made for an import whose [contents] went into it, stays when
  /// it holds anything or nothing in it failed: an empty folder copied from
  /// the user's files is theirs. One left empty because what was meant for it
  /// failed comes out again, so the library doesn't show an import that
  /// didn't happen. What it holds is read from the library, not the import:
  /// the user can move work into the folder while the import runs.
  Future<ImportBatchResult> _keepImportedFolder(
    Folder folder,
    ImportBatchResult contents,
  ) async {
    bool holdsSomething() =>
        ref
            .read(localLibraryViewProvider)
            .strategies
            .value
            .any((strategy) => strategy.folderId == folder.id) ||
        const LocalLibrary()
            .storedFolders
            .any((child) => child.parentID == folder.id);
    if (contents.issues.isNotEmpty && !holdsSomething()) {
      (await const LocalLibrary().deleteFolder(folder.id)).orThrow();
      return contents;
    }
    return const ImportBatchResult(
      strategiesImported: 0,
      foldersCreated: 1,
      themeProfilesImported: 0,
      globalStateRestored: false,
      issues: [],
    ).merge(contents);
  }

  Future<ImportBatchResult> _importZipArchive({
    required File zipFile,
    required String? parentFolderId,
  }) async {
    final archive = ZipDecoder().decodeBytes(await zipFile.readAsBytes());
    _ZipManifestData? manifestData;
    try {
      manifestData = _loadManifestFromArchive(archive);
      if (manifestData != null) {
        _validateArchiveManifestFromZip(manifestData);
      }
    } on NewerVersionImportException {
      return _newerArchive(zipFile.path);
    } catch (error, stackTrace) {
      _reportImportFailure(
        'Failed to import manifest zip ${zipFile.path}.',
        error: error,
        stackTrace: stackTrace,
        source: 'StrategyImportExportService._importZipArchive',
      );
      return ImportBatchResult(
        strategiesImported: 0,
        foldersCreated: 0,
        themeProfilesImported: 0,
        globalStateRestored: false,
        issues: [
          ImportIssue(
            path: zipFile.path,
            code: ImportIssueCode.invalidArchiveMetadata,
          ),
        ],
      ).merge(
        await _importLegacyZipArchiveFromEntries(
          archive: archive,
          parentFolderId: parentFolderId,
          zipFileName: _importedName(path.basename(zipFile.path)),
        ),
      );
    }

    if (manifestData != null) {
      return _importManifestArchiveFromZip(
        manifestData: manifestData,
        parentFolderId: parentFolderId,
      );
    }

    return _importLegacyZipArchiveFromEntries(
      archive: archive,
      parentFolderId: parentFolderId,
      zipFileName: _importedName(path.basename(zipFile.path)),
    );
  }

  _ZipManifestData? _loadManifestFromArchive(Archive archive) {
    final filesByPath = <String, ArchiveFile>{};
    for (final entry in archive) {
      if (!entry.isFile) {
        continue;
      }
      filesByPath[normalizeArchivePath(entry.name)] = entry;
    }

    final manifestPaths = filesByPath.keys
        .where((pathValue) =>
            path.posix.basename(pathValue) == archiveMetadataFileName)
        .toList(growable: false);
    if (manifestPaths.isEmpty) {
      return null;
    }
    if (manifestPaths.length > 1) {
      throw const FormatException('Archive contains multiple manifest files');
    }

    final manifestArchivePath = manifestPaths.single;
    final manifestEntry = filesByPath[manifestArchivePath]!;
    final decoded = jsonDecode(utf8.decode(_archiveFileBytes(manifestEntry)));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Archive manifest must decode to an object');
    }
    _throwIfArchiveIsTooNew(decoded);

    final rootPrefix = path.posix.dirname(manifestArchivePath);
    return _ZipManifestData(
      manifest: ArchiveManifest.fromJson(decoded),
      rootPrefix: rootPrefix == '.' ? '' : rootPrefix,
      filesByPath: filesByPath,
      manifestArchivePath: manifestArchivePath,
    );
  }

  List<int> _archiveFileBytes(ArchiveFile entry) {
    return entry.content as List<int>;
  }

  /// A newer Icarus may lay out its archives differently, so one of those is
  /// never read as an old archive without a manifest.
  static void _throwIfArchiveIsTooNew(Map<String, dynamic> manifest) {
    // Read the way the manifest parser reads it, which takes "2" as 2.
    final schemaVersion = int.tryParse('${manifest['schemaVersion']}');
    if (schemaVersion != null && schemaVersion > archiveManifestSchemaVersion) {
      throw NewerVersionImportException(
        importedVersion: schemaVersion,
        currentVersion: archiveManifestSchemaVersion,
      );
    }
  }

  ImportBatchResult _newerArchive(String archivePath) => ImportBatchResult(
        strategiesImported: 0,
        foldersCreated: 0,
        issues: [
          ImportIssue(path: archivePath, code: ImportIssueCode.newerVersion),
        ],
      );

  Future<File> _writeArchiveEntryToTempFile({
    required ArchiveFile archiveFile,
    required Directory tempDirectory,
  }) async {
    final baseName = path.basename(normalizeArchivePath(archiveFile.name));
    final file = File(path.join(tempDirectory.path, baseName));
    await file.parent.create(recursive: true);
    await file.writeAsBytes(_archiveFileBytes(archiveFile));
    return file;
  }

  Future<ImportBatchResult> _importManifestArchiveFromZip({
    required _ZipManifestData manifestData,
    required String? parentFolderId,
  }) async {
    final total = _ImportBatchTotal();
    var profileIdRemap = const <String, String>{};

    if (manifestData.manifest.archiveType == ArchiveType.libraryBackup) {
      final globals = manifestData.manifest.globals;
      if (globals == null) {
        throw const FormatException(
            'Library backup archive is missing globals');
      }
      final globalImportResult = await _importArchiveGlobals(globals);
      profileIdRemap = globalImportResult.profileIdRemap;
      total.add(
        ImportBatchResult(
          strategiesImported: 0,
          foldersCreated: 0,
          themeProfilesImported: globalImportResult.themeProfilesImported,
          globalStateRestored: globalImportResult.globalStateRestored,
          issues: const [],
        ),
      );
    }

    final folderEntries = [...manifestData.manifest.folders]..sort((a, b) {
        final depthCompare = _archivePathDepth(a.archivePath)
            .compareTo(_archivePathDepth(b.archivePath));
        if (depthCompare != 0) {
          return depthCompare;
        }
        return a.archivePath.compareTo(b.archivePath);
      });

    final localFolderIdsByManifestId = <String, String>{};
    for (final folderEntry in folderEntries) {
      final resolvedParentFolderId = folderEntry.parentManifestId == null
          ? (manifestData.manifest.archiveType == ArchiveType.folderTree
              ? parentFolderId
              : null)
          : localFolderIdsByManifestId[folderEntry.parentManifestId!];
      if (folderEntry.parentManifestId != null &&
          resolvedParentFolderId == null) {
        throw FormatException(
          'Missing parent folder mapping for ${folderEntry.manifestId}',
        );
      }

      final createdFolder = await _createImportedFolder(
        name: folderEntry.name,
        parentFolderId: resolvedParentFolderId,
        iconId: folderEntry.iconId,
        color: folderEntry.color,
        customColor: folderEntry.customColorValue == null
            ? null
            : Color(folderEntry.customColorValue!),
      );
      localFolderIdsByManifestId[folderEntry.manifestId] = createdFolder.id;
      total.add(
        const ImportBatchResult(
          strategiesImported: 0,
          foldersCreated: 1,
          themeProfilesImported: 0,
          globalStateRestored: false,
          issues: [],
        ),
      );
    }

    final materializedDirectory =
        await Directory.systemTemp.createTemp('icarus-zip-manifest-import');
    try {
      for (final strategyEntry in [...manifestData.manifest.strategies]
        ..sort((a, b) => a.archivePath.compareTo(b.archivePath))) {
        final targetFolderId = strategyEntry.folderManifestId == null
            ? null
            : localFolderIdsByManifestId[strategyEntry.folderManifestId!];
        final archivePath = _zipArchiveAbsolutePath(
          rootPrefix: manifestData.rootPrefix,
          relativePath: strategyEntry.archivePath,
        );
        final archiveFile = manifestData.filesByPath[archivePath];
        if (archiveFile == null) {
          throw FormatException('Missing strategy file: $archivePath');
        }

        try {
          final tempFile = await _writeArchiveEntryToTempFile(
            archiveFile: archiveFile,
            tempDirectory: materializedDirectory,
          );
          await _importStrategyFile(
            file: XFile(tempFile.path),
            targetFolderId: targetFolderId,
            displayNameOverride: strategyEntry.name,
            themeProfileIdRemap: profileIdRemap,
          );
          total.add(
            const ImportBatchResult(
              strategiesImported: 1,
              foldersCreated: 0,
              themeProfilesImported: 0,
              globalStateRestored: false,
              issues: [],
            ),
          );
        } on NewerVersionImportException {
          total.add(
            ImportBatchResult(
              strategiesImported: 0,
              foldersCreated: 0,
              themeProfilesImported: 0,
              globalStateRestored: false,
              issues: [
                ImportIssue(
                  path: archivePath,
                  code: ImportIssueCode.newerVersion,
                ),
              ],
            ),
          );
        } catch (error, stackTrace) {
          _reportImportFailure(
            'Failed to import manifest strategy $archivePath.',
            error: error,
            stackTrace: stackTrace,
            source: 'StrategyImportExportService._importManifestArchiveFromZip',
          );
          total.add(
            ImportBatchResult(
              strategiesImported: 0,
              foldersCreated: 0,
              themeProfilesImported: 0,
              globalStateRestored: false,
              issues: [
                ImportIssue.strategyNotImported(archivePath, error),
              ],
            ),
          );
        }
      }
    } finally {
      try {
        await materializedDirectory.delete(recursive: true);
      } catch (_) {}
    }

    final undeclaredIssues = _collectUndeclaredZipArchiveIssues(manifestData);
    if (undeclaredIssues.isNotEmpty) {
      total.add(
        ImportBatchResult(
          strategiesImported: 0,
          foldersCreated: 0,
          themeProfilesImported: 0,
          globalStateRestored: false,
          issues: undeclaredIssues,
        ),
      );
    }

    return total.result;
  }

  void _validateArchiveManifestFromZip(_ZipManifestData manifestData) {
    final manifest = manifestData.manifest;
    final folderIds = <String>{};
    final folderPaths = <String>{};
    final rootFolders = <ArchiveFolderEntry>[];

    for (final folder in manifest.folders) {
      if (!folderIds.add(folder.manifestId)) {
        throw FormatException(
            'Duplicate folder manifest ID: ${folder.manifestId}');
      }
      if (!folderPaths.add(folder.archivePath)) {
        throw FormatException(
            'Duplicate folder archive path: ${folder.archivePath}');
      }
      if (folder.parentManifestId == null) {
        rootFolders.add(folder);
      } else if (!manifest.folders.any(
          (candidate) => candidate.manifestId == folder.parentManifestId)) {
        throw FormatException('Missing parent folder for ${folder.manifestId}');
      }
    }

    if (manifest.archiveType == ArchiveType.folderTree) {
      if (rootFolders.length != 1) {
        throw const FormatException(
            'Folder tree archives must contain one root');
      }
      if (rootFolders.single.archivePath.isNotEmpty) {
        throw const FormatException(
          'Folder tree root folder must use the manifest root path',
        );
      }
    }

    final knownFolderIds =
        manifest.folders.map((folder) => folder.manifestId).toSet();
    final strategyPaths = <String>{};
    for (final strategy in manifest.strategies) {
      if (!strategyPaths.add(strategy.archivePath)) {
        throw FormatException(
          'Duplicate strategy archive path: ${strategy.archivePath}',
        );
      }
      if (strategy.folderManifestId != null &&
          !knownFolderIds.contains(strategy.folderManifestId)) {
        throw FormatException(
          'Unknown strategy folder reference: ${strategy.folderManifestId}',
        );
      }
      if (manifest.archiveType == ArchiveType.folderTree &&
          strategy.folderManifestId == null) {
        throw const FormatException(
          'Folder tree strategies must reference the exported root folder',
        );
      }
      final archivePath = _zipArchiveAbsolutePath(
        rootPrefix: manifestData.rootPrefix,
        relativePath: strategy.archivePath,
      );
      if (!manifestData.filesByPath.containsKey(archivePath)) {
        throw FormatException('Missing strategy file: $archivePath');
      }
    }
  }

  String _zipArchiveAbsolutePath({
    required String rootPrefix,
    required String relativePath,
  }) {
    return normalizeArchivePath(
      rootPrefix.isEmpty
          ? relativePath
          : path.posix.join(rootPrefix, relativePath),
    );
  }

  List<ImportIssue> _collectUndeclaredZipArchiveIssues(
    _ZipManifestData manifestData,
  ) {
    final allowedFiles = <String>{manifestData.manifestArchivePath};
    for (final strategy in manifestData.manifest.strategies) {
      allowedFiles.add(
        _zipArchiveAbsolutePath(
          rootPrefix: manifestData.rootPrefix,
          relativePath: strategy.archivePath,
        ),
      );
    }

    final issues = <ImportIssue>[];
    for (final archivePath in manifestData.filesByPath.keys) {
      if (!allowedFiles.contains(archivePath) &&
          !_shouldIgnoreImportedEntityName(path.posix.basename(archivePath))) {
        issues.add(
          ImportIssue(
            path: archivePath,
            code: ImportIssueCode.unsupportedFile,
          ),
        );
      }
    }
    return issues;
  }

  Future<ImportBatchResult> _importLegacyZipArchiveFromEntries({
    required Archive archive,
    required String? parentFolderId,
    required String zipFileName,
  }) async {
    final filesByPath = <String, ArchiveFile>{};
    for (final entry in archive) {
      if (!entry.isFile) {
        continue;
      }
      final normalizedPath = normalizeArchivePath(entry.name);
      if (_shouldIgnoreImportedEntityName(
          path.posix.basename(normalizedPath))) {
        continue;
      }
      filesByPath[normalizedPath] = entry;
    }

    final topLevelSegments = <String>{};
    final looseTopLevelIca = <String>[];
    for (final archivePath in filesByPath.keys) {
      final segments = archivePath.split('/');
      if (segments.isEmpty) {
        continue;
      }
      topLevelSegments.add(segments.first);
      if (segments.length == 1 &&
          path.extension(archivePath).toLowerCase() == '.ica') {
        looseTopLevelIca.add(archivePath);
      }
    }

    if (topLevelSegments.length == 1 && looseTopLevelIca.isEmpty) {
      return _importLegacyZipDirectory(
        directoryPrefix: topLevelSegments.single,
        filesByPath: filesByPath,
        parentFolderId: parentFolderId,
      );
    }

    final wrapperFolder = await _createImportedFolder(
      name: zipFileName,
      parentFolderId: parentFolderId,
    );

    return _keepImportedFolder(
      wrapperFolder,
      await _importLegacyZipEntitiesIntoFolder(
        parentPrefix: '',
        filesByPath: filesByPath,
        parentFolderId: wrapperFolder.id,
      ),
    );
  }

  Future<ImportBatchResult> _importLegacyZipDirectory({
    required String directoryPrefix,
    required Map<String, ArchiveFile> filesByPath,
    required String? parentFolderId,
  }) async {
    final importedFolder = await _createImportedFolder(
      name: path.posix.basename(directoryPrefix),
      parentFolderId: parentFolderId,
    );

    return _keepImportedFolder(
      importedFolder,
      await _importLegacyZipEntitiesIntoFolder(
        parentPrefix: directoryPrefix,
        filesByPath: filesByPath,
        parentFolderId: importedFolder.id,
      ),
    );
  }

  Future<ImportBatchResult> _importLegacyZipEntitiesIntoFolder({
    required String parentPrefix,
    required Map<String, ArchiveFile> filesByPath,
    required String parentFolderId,
  }) async {
    final directDirectories = <String>{};
    final directFiles = <String>[];
    final normalizedParentPrefix = normalizeArchivePath(parentPrefix);

    for (final archivePath in filesByPath.keys) {
      final parentPath = path.posix.dirname(archivePath);
      if (normalizedParentPrefix.isEmpty) {
        if (parentPath == '.') {
          directFiles.add(archivePath);
        } else if (!parentPath.contains('/')) {
          directDirectories.add(parentPath);
        }
        continue;
      }

      if (parentPath == normalizedParentPrefix) {
        directFiles.add(archivePath);
        continue;
      }

      if (archivePath.startsWith('$normalizedParentPrefix/')) {
        final remainder =
            archivePath.substring(normalizedParentPrefix.length + 1);
        if (remainder.isEmpty || !remainder.contains('/')) {
          continue;
        }
        final childDirectory = remainder.substring(0, remainder.indexOf('/'));
        directDirectories.add(
          normalizeArchivePath(
            path.posix.join(normalizedParentPrefix, childDirectory),
          ),
        );
      }
    }

    final total = _ImportBatchTotal();

    final tempDirectory =
        await Directory.systemTemp.createTemp('icarus-zip-legacy-import');
    try {
      final sortedDirectories = directDirectories.toList()..sort();
      for (final directoryPrefix in sortedDirectories) {
        total.add(
          await _importLegacyZipDirectory(
            directoryPrefix: directoryPrefix,
            filesByPath: filesByPath,
            parentFolderId: parentFolderId,
          ),
        );
      }

      directFiles.sort();
      for (final archivePath in directFiles) {
        if (path.extension(archivePath).toLowerCase() != '.ica') {
          total.add(
            ImportBatchResult(
              strategiesImported: 0,
              foldersCreated: 0,
              themeProfilesImported: 0,
              globalStateRestored: false,
              issues: [
                ImportIssue(
                  path: archivePath,
                  code: ImportIssueCode.unsupportedFile,
                ),
              ],
            ),
          );
          continue;
        }

        try {
          final tempFile = await _writeArchiveEntryToTempFile(
            archiveFile: filesByPath[archivePath]!,
            tempDirectory: tempDirectory,
          );
          await _importStrategyFile(
            file: XFile(tempFile.path),
            targetFolderId: parentFolderId,
          );
          total.add(
            const ImportBatchResult(
              strategiesImported: 1,
              foldersCreated: 0,
              themeProfilesImported: 0,
              globalStateRestored: false,
              issues: [],
            ),
          );
        } on NewerVersionImportException {
          total.add(
            ImportBatchResult(
              strategiesImported: 0,
              foldersCreated: 0,
              themeProfilesImported: 0,
              globalStateRestored: false,
              issues: [
                ImportIssue(
                  path: archivePath,
                  code: ImportIssueCode.newerVersion,
                ),
              ],
            ),
          );
        } catch (error, stackTrace) {
          _reportImportFailure(
            'Failed to import zip strategy $archivePath.',
            error: error,
            stackTrace: stackTrace,
            source:
                'StrategyImportExportService._importLegacyZipEntitiesIntoFolder',
          );
          total.add(
            ImportBatchResult(
              strategiesImported: 0,
              foldersCreated: 0,
              themeProfilesImported: 0,
              globalStateRestored: false,
              issues: [
                ImportIssue.strategyNotImported(archivePath, error),
              ],
            ),
          );
        }
      }
    } finally {
      try {
        await tempDirectory.delete(recursive: true);
      } catch (_) {}
    }

    return total.result;
  }

  Future<_ManifestImportData?> _loadManifestIfPresent(
    Directory directory,
  ) async {
    final manifestFile =
        File(path.join(directory.path, archiveMetadataFileName));
    if (!await manifestFile.exists()) {
      return null;
    }

    final raw = await manifestFile.readAsString();
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Archive metadata must decode to an object');
    }
    _throwIfArchiveIsTooNew(decoded);

    return _ManifestImportData(
      rootDirectory: directory,
      manifestFile: manifestFile,
      manifest: ArchiveManifest.fromJson(decoded),
    );
  }

  Future<ImportBatchResult> _importManifestArchive({
    required _ManifestImportData manifestData,
    required String? parentFolderId,
  }) async {
    _validateArchiveManifest(manifestData);

    final total = _ImportBatchTotal();
    var profileIdRemap = const <String, String>{};

    if (manifestData.manifest.archiveType == ArchiveType.libraryBackup) {
      final globals = manifestData.manifest.globals;
      if (globals == null) {
        throw const FormatException(
            'Library backup archive is missing globals');
      }
      final globalImportResult = await _importArchiveGlobals(globals);
      profileIdRemap = globalImportResult.profileIdRemap;
      total.add(
        ImportBatchResult(
          strategiesImported: 0,
          foldersCreated: 0,
          themeProfilesImported: globalImportResult.themeProfilesImported,
          globalStateRestored: globalImportResult.globalStateRestored,
          issues: const [],
        ),
      );
    }

    final folderEntries = [...manifestData.manifest.folders]..sort((a, b) {
        final depthCompare = _archivePathDepth(a.archivePath)
            .compareTo(_archivePathDepth(b.archivePath));
        if (depthCompare != 0) {
          return depthCompare;
        }
        return a.archivePath.compareTo(b.archivePath);
      });

    final localFolderIdsByManifestId = <String, String>{};
    for (final folderEntry in folderEntries) {
      final resolvedParentFolderId = folderEntry.parentManifestId == null
          ? (manifestData.manifest.archiveType == ArchiveType.folderTree
              ? parentFolderId
              : null)
          : localFolderIdsByManifestId[folderEntry.parentManifestId!];
      if (folderEntry.parentManifestId != null &&
          resolvedParentFolderId == null) {
        throw FormatException(
          'Missing parent folder mapping for ${folderEntry.manifestId}',
        );
      }

      final createdFolder = await _createImportedFolder(
        name: folderEntry.name,
        parentFolderId: resolvedParentFolderId,
        iconId: folderEntry.iconId,
        color: folderEntry.color,
        customColor: folderEntry.customColorValue == null
            ? null
            : Color(folderEntry.customColorValue!),
      );
      localFolderIdsByManifestId[folderEntry.manifestId] = createdFolder.id;
      total.add(
        const ImportBatchResult(
          strategiesImported: 0,
          foldersCreated: 1,
          themeProfilesImported: 0,
          globalStateRestored: false,
          issues: [],
        ),
      );
    }

    final strategyEntries = [...manifestData.manifest.strategies]
      ..sort((a, b) => a.archivePath.compareTo(b.archivePath));
    for (final strategyEntry in strategyEntries) {
      final targetFolderId = strategyEntry.folderManifestId == null
          ? null
          : localFolderIdsByManifestId[strategyEntry.folderManifestId!];
      if (strategyEntry.folderManifestId != null && targetFolderId == null) {
        throw FormatException(
          'Missing folder mapping for strategy ${strategyEntry.archivePath}',
        );
      }

      try {
        await _importStrategyFile(
          file: XFile(
            _archivePathToFile(
              manifestData.rootDirectory,
              strategyEntry.archivePath,
            ).path,
          ),
          targetFolderId: targetFolderId,
          displayNameOverride: strategyEntry.name,
          themeProfileIdRemap: profileIdRemap,
        );
        total.add(
          const ImportBatchResult(
            strategiesImported: 1,
            foldersCreated: 0,
            themeProfilesImported: 0,
            globalStateRestored: false,
            issues: [],
          ),
        );
      } on NewerVersionImportException {
        total.add(
          ImportBatchResult(
            strategiesImported: 0,
            foldersCreated: 0,
            themeProfilesImported: 0,
            globalStateRestored: false,
            issues: [
              ImportIssue(
                path: strategyEntry.archivePath,
                code: ImportIssueCode.newerVersion,
              ),
            ],
          ),
        );
      } catch (error, stackTrace) {
        _reportImportFailure(
          'Failed to import manifest strategy ${strategyEntry.archivePath}.',
          error: error,
          stackTrace: stackTrace,
          source: 'StrategyImportExportService._importManifestArchive',
        );
        total.add(
          ImportBatchResult(
            strategiesImported: 0,
            foldersCreated: 0,
            themeProfilesImported: 0,
            globalStateRestored: false,
            issues: [
              ImportIssue.strategyNotImported(strategyEntry.archivePath, error),
            ],
          ),
        );
      }
    }

    final undeclaredIssues = await _collectUndeclaredArchiveIssues(
      manifestData: manifestData,
    );
    if (undeclaredIssues.isNotEmpty) {
      total.add(
        ImportBatchResult(
          strategiesImported: 0,
          foldersCreated: 0,
          themeProfilesImported: 0,
          globalStateRestored: false,
          issues: undeclaredIssues,
        ),
      );
    }

    return total.result;
  }

  void _validateArchiveManifest(_ManifestImportData manifestData) {
    final manifest = manifestData.manifest;
    final folderIds = <String>{};
    final folderPaths = <String>{};
    final rootFolders = <ArchiveFolderEntry>[];

    for (final folder in manifest.folders) {
      if (!folderIds.add(folder.manifestId)) {
        throw FormatException(
            'Duplicate folder manifest ID: ${folder.manifestId}');
      }
      if (!folderPaths.add(folder.archivePath)) {
        throw FormatException(
            'Duplicate folder archive path: ${folder.archivePath}');
      }
      if (folder.parentManifestId == null) {
        rootFolders.add(folder);
      } else if (!manifest.folders.any(
          (candidate) => candidate.manifestId == folder.parentManifestId)) {
        throw FormatException('Missing parent folder for ${folder.manifestId}');
      }
    }

    if (manifest.archiveType == ArchiveType.folderTree) {
      if (rootFolders.length != 1) {
        throw const FormatException(
            'Folder tree archives must contain one root');
      }
      if (rootFolders.single.archivePath.isNotEmpty) {
        throw const FormatException(
          'Folder tree root folder must use the manifest root path',
        );
      }
    }

    final knownFolderIds =
        manifest.folders.map((folder) => folder.manifestId).toSet();
    final strategyPaths = <String>{};
    for (final strategy in manifest.strategies) {
      if (!strategyPaths.add(strategy.archivePath)) {
        throw FormatException(
          'Duplicate strategy archive path: ${strategy.archivePath}',
        );
      }
      if (strategy.folderManifestId != null &&
          !knownFolderIds.contains(strategy.folderManifestId)) {
        throw FormatException(
          'Unknown strategy folder reference: ${strategy.folderManifestId}',
        );
      }
      if (manifest.archiveType == ArchiveType.folderTree &&
          strategy.folderManifestId == null) {
        throw const FormatException(
          'Folder tree strategies must reference the exported root folder',
        );
      }
      if (!_archivePathToFile(manifestData.rootDirectory, strategy.archivePath)
          .existsSync()) {
        throw FormatException('Missing strategy file: ${strategy.archivePath}');
      }
    }
  }

  int _archivePathDepth(String archivePath) {
    if (archivePath.isEmpty) {
      return 0;
    }
    return archivePath.split('/').length;
  }

  File _archivePathToFile(Directory rootDirectory, String archivePath) {
    final normalized = normalizeArchivePath(archivePath);
    final segments =
        normalized.isEmpty ? const <String>[] : normalized.split('/');
    return File(path.joinAll([rootDirectory.path, ...segments]));
  }

  Future<List<ImportIssue>> _collectUndeclaredArchiveIssues({
    required _ManifestImportData manifestData,
  }) async {
    final allowedFiles = <String>{archiveMetadataFileName};
    final allowedDirectories = <String>{};

    void addAllowedDirectoryAncestors(String archivePath) {
      var current = normalizeArchivePath(archivePath);
      if (current.isEmpty) {
        return;
      }
      while (current.isNotEmpty && current != '.') {
        allowedDirectories.add(current);
        final parent = path.posix.dirname(current);
        if (parent == '.' || parent == current) {
          break;
        }
        current = parent;
      }
    }

    for (final folder in manifestData.manifest.folders) {
      addAllowedDirectoryAncestors(folder.archivePath);
    }
    for (final strategy in manifestData.manifest.strategies) {
      final normalizedPath = normalizeArchivePath(strategy.archivePath);
      allowedFiles.add(normalizedPath);
      final parentDirectory = path.posix.dirname(normalizedPath);
      if (parentDirectory != '.') {
        addAllowedDirectoryAncestors(parentDirectory);
      }
    }

    final issues = <ImportIssue>[];
    await for (final entity in manifestData.rootDirectory
        .list(recursive: true, followLinks: false)) {
      final relativePath = normalizeArchivePath(
        path.relative(entity.path, from: manifestData.rootDirectory.path),
      );
      if (relativePath.isEmpty) {
        continue;
      }

      if (entity is File) {
        if (!allowedFiles.contains(relativePath)) {
          issues.add(
            ImportIssue(
              path: entity.path,
              code: ImportIssueCode.unsupportedFile,
            ),
          );
        }
        continue;
      }

      final directoryAllowed = allowedDirectories.contains(relativePath) ||
          allowedFiles.any((allowed) => allowed.startsWith('$relativePath/'));
      if (!directoryAllowed) {
        issues.add(
          ImportIssue(
            path: entity.path,
            code: ImportIssueCode.unsupportedFile,
          ),
        );
      }
    }

    return issues;
  }

  Future<_GlobalImportResult> _importArchiveGlobals(
    ArchiveGlobals globals,
  ) async {
    await MapThemeProfilesProvider.bootstrap();

    final profileBox =
        Hive.box<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
    final favoriteAgentsBox = Hive.box<bool>(HiveBoxNames.favoriteAgentsBox);

    final profileIdRemap = <String, String>{};
    var themeProfilesImported = 0;

    final existingProfiles = profileBox.values.toList();
    for (final importedProfile in globals.themeProfiles) {
      if (importedProfile.isBuiltIn) {
        if (profileBox.get(importedProfile.id) != null) {
          profileIdRemap[importedProfile.id] = importedProfile.id;
        }
        continue;
      }

      final matchingExisting = existingProfiles.firstWhere(
        (existing) =>
            !existing.isBuiltIn &&
            existing.name == importedProfile.name &&
            existing.palette == importedProfile.palette,
        orElse: () => MapThemeProfile(
          id: '',
          name: '',
          palette: MapThemeProfilesProvider.immutableDefaultPalette,
          isBuiltIn: false,
        ),
      );

      if (matchingExisting.id.isNotEmpty) {
        profileIdRemap[importedProfile.id] = matchingExisting.id;
        continue;
      }

      var localProfileId = importedProfile.id;
      if (profileBox.get(localProfileId) != null ||
          MapThemeProfilesProvider.immutableBuiltInProfiles
              .any((profile) => profile.id == localProfileId)) {
        localProfileId = const Uuid().v4();
      }

      final createdProfile = MapThemeProfile(
        id: localProfileId,
        name: importedProfile.name,
        palette: importedProfile.palette,
        isBuiltIn: false,
      );
      await profileBox.put(createdProfile.id, createdProfile);
      existingProfiles.add(createdProfile);
      profileIdRemap[importedProfile.id] = createdProfile.id;
      themeProfilesImported++;
    }

    final resolvedDefaultProfileId = globals
                .defaultThemeProfileIdForNewStrategies ==
            null
        ? MapThemeProfilesProvider.immutableDefaultProfileId
        : profileIdRemap[globals.defaultThemeProfileIdForNewStrategies!] ??
            (profileBox.get(globals.defaultThemeProfileIdForNewStrategies!) !=
                    null
                ? globals.defaultThemeProfileIdForNewStrategies!
                : MapThemeProfilesProvider.immutableDefaultProfileId);

    await ref.read(appPreferencesProvider.notifier).restoreFromBackup(
          (AppPreferences currentPreferences) => currentPreferences.copyWith(
            defaultThemeProfileIdForNewStrategies: resolvedDefaultProfileId,
            showSpawnBarrier:
                globals.showSpawnBarrier ?? currentPreferences.showSpawnBarrier,
            showUltOrbs: globals.showUltOrbs ?? currentPreferences.showUltOrbs,
            showRegionNames:
                globals.showRegionNames ?? currentPreferences.showRegionNames,
            backgroundDotOpacity:
                globals.backgroundDotOpacity?.clamp(0.0, 1.0) ??
                    currentPreferences.backgroundDotOpacity,
            viewConeOpacity: globals.viewConeOpacity
                    ?.clamp(AppPreferences.minViewConeOpacity, 1.0) ??
                currentPreferences.viewConeOpacity,
            customColorValues: globals.hasCustomColorValues
                ? globals.customColorValues
                    .where((value) => value >= 0 && value <= 0xFFFFFFFF)
                    .take(ColorLibraryController.customColorLimit)
                    .toList(growable: false)
                : currentPreferences.customColorValues,
          ),
        );

    await favoriteAgentsBox.clear();
    for (final favorite in globals.favoriteAgentTypes()) {
      await favoriteAgentsBox.put(favorite.name, true);
    }

    await ref.read(mapThemeProfilesProvider.notifier).refreshFromHive();
    ref.invalidate(favoriteAgentsProvider);

    return _GlobalImportResult(
      themeProfilesImported: themeProfilesImported,
      globalStateRestored: true,
      profileIdRemap: profileIdRemap,
    );
  }

  /// Saves [file] to the local library.
  Future<void> _importStrategyFile({
    required XFile file,
    required String? targetFolderId,
    String? displayNameOverride,
    Map<String, String> themeProfileIdRemap = const {},
  }) async {
    final newID = const Uuid().v4();
    final isZip = await isZipFile(File(file.path));

    log('Is ZIP file: $isZip');
    final bytes = await file.readAsBytes();
    String jsonData = '';
    var saved = false;

    try {
      if (isZip) {
        final archive = ZipDecoder().decodeBytes(bytes);

        final imageFolder = await PlacedImageProvider.getImageFolder(newID);
        final tempDirectory = await getTempDirectory(newID);

        await _extractArchiveEntriesToDisk(
          archive: archive,
          destination: tempDirectory,
        );

        final tempDirectoryList = tempDirectory.listSync();
        log('Temp directory list: ${tempDirectoryList.length}.');

        for (final fileEntity in tempDirectoryList) {
          if (fileEntity is File) {
            log(fileEntity.path);
            if (path.extension(fileEntity.path) == '.json') {
              log('Found JSON file');
              jsonData = await fileEntity.readAsString();
            } else if (path.extension(fileEntity.path) != '.ica') {
              // Only an image file the strategy can show is kept.
              final fileName = imageFileName(
                path.basenameWithoutExtension(fileEntity.path),
                path.extension(fileEntity.path),
              );
              if (fileName != null) {
                await fileEntity.copy(path.join(imageFolder.path, fileName));
              }
            }
          }
        }
        if (jsonData.isEmpty) {
          throw Exception('No .ica file found');
        }
      } else {
        jsonData = await file.readAsString();
      }

      final json = jsonDecode(jsonData) as Map<String, dynamic>;
      final versionNumber = int.tryParse(json['versionNumber'].toString()) ??
          Settings.versionNumber;
      _throwIfImportedVersionIsTooNew(versionNumber);

      final strategyName = displayNameOverride ?? _importedName(file.name);
      final drawingData = StrategyPage.drawingsFromJson(
        json['drawingData'] ?? [],
        strategyName: strategyName,
        pageName: StrategyMigrator.legacyPageName,
      );
      final agentData =
          AgentProvider.fromJson(jsonEncode(json['agentData'] ?? []))
              .whereType<PlacedAgent>()
              .toList(growable: false);
      final abilityData =
          AbilityProvider.fromJson(jsonEncode(json['abilityData'] ?? []));
      final mapData = MapProvider.fromJson(jsonEncode(json['mapData']));
      final textData =
          TextProvider.fromJson(jsonEncode(json['textData'] ?? []));

      List<PlacedImage> imageData = [];
      if (!kIsWeb) {
        if (isZip) {
          imageData = await PlacedImageProvider.fromJson(
            jsonString: jsonEncode(json['imageData'] ?? []),
            strategyID: newID,
          );
        } else {
          log('Legacy image data loading');
          imageData = await PlacedImageProvider.legacyFromJson(
            jsonString: jsonEncode(json['imageData'] ?? []),
            strategyID: newID,
          );
        }
      }

      final StrategySettings settingsData;
      final bool isAttack;
      final List<PlacedUtility> utilityData;

      if (json['settingsData'] != null) {
        settingsData = ref
            .read(strategySettingsProvider.notifier)
            .fromJson(jsonEncode(json['settingsData']));
      } else {
        settingsData = StrategySettings();
      }

      if (json['isAttack'] != null) {
        isAttack = json['isAttack'] == 'true' ? true : false;
      } else {
        isAttack = true;
      }

      if (json['utilityData'] != null) {
        utilityData = UtilityProvider.fromJson(jsonEncode(json['utilityData']));
      } else {
        utilityData = [];
      }

      final importedThemeOverridePalette =
          json['themePalette'] is Map<String, dynamic>
              ? MapThemePalette.fromJson(json['themePalette'])
              : (json['themePalette'] is Map
                  ? MapThemePalette.fromJson(
                      Map<String, dynamic>.from(json['themePalette']),
                    )
                  : null);
      final rawImportedThemeProfileId = json['themeProfileId'];
      final importedThemeProfileId = rawImportedThemeProfileId is String &&
              rawImportedThemeProfileId.isNotEmpty
          ? rawImportedThemeProfileId
          : null;
      final remappedThemeProfileId = importedThemeProfileId == null
          ? null
          : (themeProfileIdRemap[importedThemeProfileId] ??
              importedThemeProfileId);
      // A profile this machine doesn't have (someone else's custom profile,
      // or a built-in from a newer Icarus) would draw in Default colors. The
      // file carries the palette, so the strategy keeps it as its own.
      final profileIsHere = remappedThemeProfileId != null &&
          Hive.box<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox)
                  .get(remappedThemeProfileId) !=
              null;
      final resolvedThemeProfileId =
          profileIsHere || importedThemeOverridePalette == null
              ? remappedThemeProfileId
              : null;

      final pages = json['pages'] != null
          ? await StrategyPage.listFromJson(
              json: jsonEncode(json['pages']),
              strategyID: newID,
              strategyName: strategyName,
              isZip: isZip,
            )
          : <StrategyPage>[];

      var newStrategy = StrategyData(
        // ignore: deprecated_member_use_from_same_package, deprecated_member_use
        drawingData: drawingData,
        // ignore: deprecated_member_use_from_same_package, deprecated_member_use
        agentData: agentData,
        // ignore: deprecated_member_use_from_same_package, deprecated_member_use
        abilityData: abilityData,
        // ignore: deprecated_member_use_from_same_package, deprecated_member_use
        textData: textData,
        // ignore: deprecated_member_use_from_same_package, deprecated_member_use
        imageData: imageData,
        // ignore: deprecated_member_use_from_same_package, deprecated_member_use
        utilityData: utilityData,
        // ignore: deprecated_member_use_from_same_package, deprecated_member_use
        isAttack: isAttack,
        // ignore: deprecated_member_use_from_same_package, deprecated_member_use
        strategySettings: settingsData,
        pages: pages,
        id: newID,
        name: strategyName,
        mapData: mapData,
        versionNumber: versionNumber,
        lastEdited: DateTime.now(),
        folderID: targetFolderId,
        themeProfileId: resolvedThemeProfileId,
        themeOverridePalette: resolvedThemeProfileId == null
            ? importedThemeOverridePalette
            : null,
      );

      newStrategy = await StrategyMigrator.migrateLegacyData(newStrategy);

      final written = await const LocalLibrary().addStrategy(newStrategy);
      saved = switch (written) {
        LibraryWritten() => true,
        LibraryWriteFailed(:final mayHaveLanded) => mayHaveLanded,
      };
      written.orThrow();
      if (targetFolderId == null) {
        _savedAtTopLevel.add((id: newStrategy.id, isFolder: false));
      }
    } finally {
      if (isZip) {
        try {
          await cleanUpTempDirectory(newID);
        } catch (_) {}
      }
      if (!saved) {
        try {
          final images = await PlacedImageProvider.getImageFolder(newID);
          await images.parent.delete(recursive: true);
        } catch (_) {
          // Only disk space; no strategy points at this folder.
        }
      }
    }
  }

  static bool isNewerVersionImportError(Object error) {
    return error is NewerVersionImportException;
  }

  @visibleForTesting
  static void throwIfImportedVersionIsTooNewForTest(int importedVersion) {
    _throwIfImportedVersionIsTooNew(importedVersion);
  }

  static void _throwIfImportedVersionIsTooNew(int importedVersion) {
    if (importedVersion <= Settings.versionNumber) {
      return;
    }

    throw NewerVersionImportException(
      importedVersion: importedVersion,
      currentVersion: Settings.versionNumber,
    );
  }

  Future<void> _flushCurrentStrategyIfNeeded() async {
    final strategyState = ref.read(strategyProvider);
    final strategyId = strategyState.strategyId;
    if (strategyState.strategyName == null || strategyId == null) {
      return;
    }
    await ref.read(strategyProvider.notifier).forceSaveNow(strategyId);
  }

  /// Exports one folder of [store], with everything under it, as a .zip
  /// that Import Backup restores.
  Future<void> exportFolder(
    String folderID, {
    LibraryWorkspace store = LibraryWorkspace.local,
  }) async {
    await _flushCurrentStrategyIfNeeded();
    final stagingDirectory = await buildFolderExportDirectoryForTest(
      folderID,
      store: store,
    );

    try {
      // The staging directory holds one directory, named for the folder.
      final folderDirectory = stagingDirectory.listSync().single;
      final outputFile = await chooseExportPath(
        ref.read(l10nProvider),
        '${path.basename(folderDirectory.path)}.zip',
      );

      if (outputFile == null) return;

      await zipExportDirectory(outputFile, stagingDirectory.path);
    } finally {
      try {
        await stagingDirectory.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// Backs up the whole library as a .zip that Import Backup restores: the
  /// local library and, signed in, the user's own cloud library beside it.
  Future<void> exportLibrary() async {
    await _flushCurrentStrategyIfNeeded();
    final stagingDirectory = await buildLibraryExportDirectoryForTest();

    try {
      final outputFile = await chooseExportPath(
        ref.read(l10nProvider),
        buildLibraryBackupFileName(DateTime.now()),
      );

      if (outputFile == null) return;

      await zipExportDirectory(outputFile, stagingDirectory.path);
    } finally {
      try {
        await stagingDirectory.delete(recursive: true);
      } catch (_) {}
    }
  }

  @visibleForTesting
  Future<Directory> buildFolderExportDirectoryForTest(
    String folderID, {
    LibraryWorkspace store = LibraryWorkspace.local,
  }) async {
    final library = store == LibraryWorkspace.cloud
        ? await _cloudFolderForExport(folderID)
        : _localLibraryForExport();
    final folder = library.folder(folderID);
    if (folder == null) {
      throw StateError("Couldn't find folder to export");
    }

    return _stagingDirectory('icarus-folder-export', (stagingDirectory) async {
      final rootDirectory = await _createUniqueChildDirectory(
        parentDirectory: stagingDirectory,
        desiredName: folder.name,
      );
      final exportState = _ArchiveExportState(rootDirectory: rootDirectory);
      await _writeFolderArchive(
        library: library,
        folder: folder,
        exportDirectory: rootDirectory,
        exportState: exportState,
        parentManifestId: null,
        currentArchivePath: '',
      );
      await _writeArchiveManifest(
        exportState: exportState,
        archiveType: ArchiveType.folderTree,
      );
    });
  }

  @visibleForTesting
  Future<Directory> buildLibraryExportDirectoryForTest() async =>
      _libraryExportDirectory([
        _localLibraryForExport(),
        if (await _cloudLibraryForExport() case final cloud?) cloud,
      ]);

  @visibleForTesting
  Future<Directory> buildLibraryExportDirectoryOfRecordsForTest({
    required List<StrategyData> strategies,
    required List<Folder> folders,
  }) {
    final byId = {for (final strategy in strategies) strategy.id: strategy};
    return _libraryExportDirectory([
      _exportLibraryOf(
        folders: folders,
        strategies: [
          for (final strategy in strategies)
            (
              id: strategy.id,
              name: strategy.name,
              folderId: strategy.folderID,
            ),
        ],
        writeStrategy: (strategy, directory) async => (
          path: await zipStrategyData(
            strategy: byId[strategy.id]!,
            saveDir: directory,
          ),
          name: strategy.name,
        ),
      ),
    ]);
  }

  Future<Directory> _libraryExportDirectory(
    List<_ExportLibrary> libraries,
  ) {
    return _stagingDirectory('icarus-library-export', (stagingDirectory) async {
      final rootDirectory = Directory(
        path.join(stagingDirectory.path, libraryBackupRootDirectoryName),
      );
      await rootDirectory.create(recursive: true);
      final rootStrategiesDirectory =
          Directory(path.join(rootDirectory.path, 'root_strategies'))
            ..createSync(recursive: true);
      final foldersDirectory =
          Directory(path.join(rootDirectory.path, 'folders'))
            ..createSync(recursive: true);

      final exportState = _ArchiveExportState(rootDirectory: rootDirectory);

      // Both stores share the top level, as My Library shows them.
      for (final library in libraries) {
        for (final strategy in library.strategiesIn(null)) {
          final written = await library.writeStrategy(
            strategy,
            rootStrategiesDirectory,
          );
          exportState.strategies.add(
            ArchiveStrategyEntry(
              name: written.name,
              archivePath: normalizeArchivePath(path.posix.join(
                'root_strategies',
                path.basename(written.path),
              )),
              folderManifestId: null,
            ),
          );
        }

        for (final rootFolder in library.foldersIn(null)) {
          final rootFolderDirectory = await _createUniqueChildDirectory(
            parentDirectory: foldersDirectory,
            desiredName: rootFolder.name,
          );
          final rootArchivePath = normalizeArchivePath(path.posix.join(
            'folders',
            path.basename(rootFolderDirectory.path),
          ));
          await _writeFolderArchive(
            library: library,
            folder: rootFolder,
            exportDirectory: rootFolderDirectory,
            exportState: exportState,
            parentManifestId: null,
            currentArchivePath: rootArchivePath,
          );
        }
      }

      await _writeArchiveManifest(
        exportState: exportState,
        archiveType: ArchiveType.libraryBackup,
        globals: _buildLibraryGlobals(),
      );
    });
  }

  /// A new temp directory filled by [fill]. When filling fails, the partial
  /// copy is removed and the error passes on.
  Future<Directory> _stagingDirectory(
    String prefix,
    Future<void> Function(Directory stagingDirectory) fill,
  ) async {
    final stagingDirectory = await Directory.systemTemp.createTemp(prefix);
    try {
      await fill(stagingDirectory);
      _confirmCloudAccount();
      return stagingDirectory;
    } catch (_) {
      try {
        await stagingDirectory.delete(recursive: true);
      } catch (_) {}
      rethrow;
    }
  }

  /// The local library as it is on disk, whichever store the screen shows.
  _ExportLibrary _localLibraryForExport() {
    if (LocalLibrary.source case LibraryNotOpened() || NoLocalLibrary()) {
      throw const LibraryNotOpenedExport();
    }
    return _localLibraryOnDisk();
  }

  _ExportLibrary _localLibraryOnDisk() => _exportLibraryOf(
        folders: ref.read(localLibraryViewProvider).onDisk.folders.value,
        strategies: [
          for (final strategy
              in ref.read(localLibraryViewProvider).onDisk.strategies.value)
            (
              id: strategy.id,
              name: strategy.name,
              folderId: strategy.folderId,
            ),
        ],
        writeStrategy: (strategy, directory) async {
          final read =
              await ref.read(exportStrategyReadsProvider).read(strategy.id);
          if (read == null) {
            final l10n = ref.read(l10nProvider);
            throw LibraryExportIncomplete.localUnreadable(l10n, strategy.name);
          }
          final file = await zipStrategyData(strategy: read, saveDir: directory);
          return (path: file, name: strategy.name);
        },
      );

  _ExportLibrary _exportLibraryOf({
    required Iterable<Folder> folders,
    required Iterable<_ExportStrategy> strategies,
    required Future<({String path, String name})> Function(
      _ExportStrategy strategy,
      Directory directory,
    ) writeStrategy,
  }) {
    final folderIds = {for (final folder in folders) folder.id};
    final underMissingParents =
        foldersUnderMissingParents(folders, folderIds.contains).toSet();
    return _ExportLibrary(
      folders: [
        for (final folder in folders)
          Folder(
            name: folder.name,
            id: folder.id,
            dateCreated: folder.dateCreated,
            iconId: folder.iconId,
            color: folder.color,
            customColor: folder.customColor,
            parentID:
                underMissingParents.contains(folder) ? null : folder.parentID,
          ),
      ],
      strategies: [
        for (final strategy in strategies)
          (
            id: strategy.id,
            name: strategy.name,
            folderId: folderIds.contains(strategy.folderId)
                ? strategy.folderId
                : null,
          ),
      ],
      writeStrategy: writeStrategy,
    );
  }

  /// The signed-in user's own cloud library, My Library's cloud half: their
  /// folders and strategies, not what others shared with them. Null when
  /// signed out, where the library is the local one alone.
  Future<_ExportLibrary?> _cloudLibraryForExport() async {
    if (!ref.read(authProvider).isAuthenticated) return null;
    final repository = await _cloudRepositoryForExport();
    final inventory = await _readCloudOrStop(repository.fetchInventory);
    return _ownedCloudLibrary(
      repository,
      inventory,
      folderIds: inventory.folders.keys.toSet(),
      withTopLevel: true,
    );
  }

  /// The cloud folder [folderId] with every folder under it and their
  /// strategies. The user's own folder is read from their inventory, like
  /// the whole library. A folder shared with them is not in it, so it is
  /// listed folder by folder: as complete as the listings, no more.
  Future<_ExportLibrary> _cloudFolderForExport(String folderId) async {
    final repository = await _cloudRepositoryForExport();
    final inventory = await _readCloudOrStop(repository.fetchInventory);
    if (inventory.folders.containsKey(folderId)) {
      return _ownedCloudLibrary(
        repository,
        inventory,
        folderIds: _subtree(folderId, parentOf: inventory.folders),
        withTopLevel: false,
      );
    }

    final tree = await _readCloudOrStop(
      () => repository.fetchFolders(scope: 'all'),
    );
    final folderIds = _subtree(
      folderId,
      parentOf: {
        for (final entry in tree) entry.folder.id: entry.folder.parentID
      },
    );
    final strategies = <_ExportStrategy>[];
    for (final id in folderIds) {
      final listed = await _readCloudOrStop(
        () => repository.fetchStrategiesForFolder(id, scope: 'all'),
      );
      strategies.addAll([
        for (final entry in listed)
          (id: entry.strategy.id, name: entry.strategy.name, folderId: id),
      ]);
    }
    return _cloudExportLibrary(
      repository,
      folders: [
        for (final entry in tree)
          if (folderIds.contains(entry.folder.id)) entry.folder,
      ],
      strategies: strategies,
    );
  }

  /// [folderIds] of the user's own cloud library, and [withTopLevel] the
  /// top level, with exactly the strategies [inventory] places in them.
  /// Names, icons and colors come from the folder tree; a folder the tree
  /// does not hold where the inventory puts it moved or went in between.
  Future<_ExportLibrary> _ownedCloudLibrary(
    ConvexStrategyRepository repository,
    CloudLibraryInventory inventory, {
    required Set<String> folderIds,
    required bool withTopLevel,
  }) async {
    final tree = {
      for (final entry in await _readCloudOrStop(
        () => repository.fetchFolders(scope: 'owned'),
      ))
        entry.folder.id: entry.folder,
    };
    final folders = <Folder>[];
    for (final id in folderIds) {
      final folder = tree[id];
      if (folder == null || folder.parentID != inventory.folders[id]) {
        throw LibraryExportIncomplete.cloudChanged(ref.read(l10nProvider));
      }
      folders.add(folder);
    }
    return _cloudExportLibrary(
      repository,
      folders: folders,
      strategies: [
        for (final MapEntry(key: id, value: folderId)
            in inventory.strategies.entries)
          if (folderId == null ? withTopLevel : folderIds.contains(folderId))
            // Its name comes with the strategy itself.
            (id: id, name: '', folderId: folderId),
      ],
    );
  }

  /// Cloud [folders] and [strategies], each strategy written from the
  /// server's full copy with its images.
  _ExportLibrary _cloudExportLibrary(
    ConvexStrategyRepository repository, {
    required List<Folder> folders,
    required List<_ExportStrategy> strategies,
  }) {
    return _ExportLibrary(
      folders: folders,
      strategies: strategies,
      writeStrategy: (strategy, directory) async {
        final snapshot = await _readCloudOrStop(
          () => repository.fetchFullSnapshot(strategy.id),
          nameOfStrategy: () => _cloudStrategyName(repository, strategy),
        );
        final StrategyData data;
        try {
          await _ensureRemoteAssetsCached(snapshot);
          data = strategyDataFromRemoteSnapshot(snapshot);
        } on FileSystemException {
          rethrow;
        } catch (error, stackTrace) {
          final l10n = ref.read(l10nProvider);
          final name = snapshot.header.name;
          Error.throwWithStackTrace(
            switch (error) {
              UnreadableDrawing() =>
                LibraryExportIncomplete.unreadableDrawing(l10n, error),
              _ImagesNotCached() => LibraryExportIncomplete.cloudImageMissing(
                  l10n,
                  name,
                  cause: error,
                ),
              _ => LibraryExportIncomplete.cloudStrategyUnreadable(
                  l10n,
                  name,
                  cause: error,
                ),
            },
            stackTrace,
          );
        }
        return (
          path: await zipStrategyData(strategy: data, saveDir: directory),
          name: data.name,
        );
      },
    );
  }

  static Set<String> _subtree(
    String folderId, {
    required Map<String, String?> parentOf,
  }) {
    final ids = {folderId};
    var grew = true;
    while (grew) {
      grew = false;
      for (final MapEntry(key: id, value: parentId) in parentOf.entries) {
        if (ids.contains(parentId) && ids.add(id)) grew = true;
      }
    }
    return ids;
  }

  /// The repository, once the cloud is reachable and this account has
  /// nothing left to send to it.
  Future<ConvexStrategyRepository> _cloudRepositoryForExport() async {
    final AppAuthState auth = ref.read(authProvider);
    if (!auth.isConvexUserReady ||
        auth.hasActiveAuthIncident ||
        !ref.read(convexConnectionSnapshotProvider)) {
      throw LibraryExportIncomplete.cloudUnreadable(ref.read(l10nProvider));
    }
    await _waitUntilCloudWorkSent();
    return ref.read(convexStrategyRepositoryProvider);
  }

  /// [read]'s answer. A strategy or folder the server no longer has was
  /// listed a moment ago, so the library changed mid-export. Only a read
  /// with no answer is put down to the connection; one of a single strategy
  /// that failed otherwise names it, by [nameOfStrategy].
  Future<T> _readCloudOrStop<T>(
    Future<T> Function() read, {
    Future<String?> Function()? nameOfStrategy,
  }) async {
    try {
      return await read();
    } catch (error, stackTrace) {
      final l10n = ref.read(l10nProvider);
      final LibraryExportIncomplete stopped;
      if (isTypedConvexNotFoundError(error)) {
        stopped = LibraryExportIncomplete.cloudChanged(l10n, cause: error);
      } else if (isConvexReadUnanswered(error) &&
          !isConvexServerFailure(error) &&
          // Thrown by this build over an answer it can't take.
          error is! Error) {
        stopped = LibraryExportIncomplete.cloudUnreadable(l10n, cause: error);
      } else if (await nameOfStrategy?.call() case final name?) {
        stopped = LibraryExportIncomplete.cloudStrategyUnreadable(
          l10n,
          name,
          cause: error,
        );
      } else {
        stopped = LibraryExportIncomplete.cloudFailed(l10n, cause: error);
      }
      Error.throwWithStackTrace(stopped, stackTrace);
    }
  }

  /// What the library calls [strategy]. The inventory holds no names, so one
  /// that came from it is looked up in its folder's list; null when that
  /// can't be read either.
  Future<String?> _cloudStrategyName(
    ConvexStrategyRepository repository,
    _ExportStrategy strategy,
  ) async {
    if (strategy.name.isNotEmpty) return strategy.name;
    try {
      final listed =
          await repository.fetchStrategiesForFolder(strategy.folderId);
      for (final entry in listed) {
        if (entry.strategy.id == strategy.id) return entry.strategy.name;
      }
    } catch (error, stackTrace) {
      log('Naming the strategy that stopped an export failed: $error',
          error: error, stackTrace: stackTrace);
    }
    return null;
  }

  /// Set once the cloud work was waited on: whether the account it belongs
  /// to is still the one signed in.
  SameAccountCheck? _cloudAccountCheck;

  /// Waits until this account has nothing left to send to the cloud, for
  /// any strategy (see [sendCloudWork]).
  Future<void> _waitUntilCloudWorkSent() async {
    try {
      _cloudAccountCheck = await sendCloudWork(ref.read);
    } on CloudWorkNotSent catch (error) {
      throw error.unreadable
          ? LibraryExportIncomplete.cloudWorkUnreadable(ref.read(l10nProvider))
          : LibraryExportIncomplete.cloudNotSynced(ref.read(l10nProvider));
    }
  }

  /// The cloud half was read as the account whose work was waited on.
  void _confirmCloudAccount() {
    try {
      _cloudAccountCheck?.call();
    } on CloudWorkNotSent {
      throw LibraryExportIncomplete.cloudChanged(ref.read(l10nProvider));
    }
  }

  Future<Directory> _createUniqueChildDirectory({
    required Directory parentDirectory,
    required String desiredName,
  }) async {
    final sanitizedName = sanitizeStrategyFileName(desiredName);
    var candidate = sanitizedName;
    var counter = 1;
    var directory = Directory(path.join(parentDirectory.path, candidate));
    while (await directory.exists()) {
      candidate = '${sanitizedName}_$counter';
      counter++;
      directory = Directory(path.join(parentDirectory.path, candidate));
    }
    await directory.create(recursive: true);
    return directory;
  }

  Future<void> _writeFolderArchive({
    required _ExportLibrary library,
    required Folder folder,
    required Directory exportDirectory,
    required _ArchiveExportState exportState,
    required String? parentManifestId,
    required String currentArchivePath,
  }) async {
    final manifestId = const Uuid().v4();
    exportState.folders.add(
      ArchiveFolderEntry(
        manifestId: manifestId,
        name: folder.name,
        parentManifestId: parentManifestId,
        archivePath: normalizeArchivePath(currentArchivePath),
        iconId: folder.iconId,
        icon: ArchiveIconDescriptor.fromIconData(folder.icon),
        color: folder.color,
        customColorValue: folder.customColor?.toARGB32(),
      ),
    );

    for (final strategy in library.strategiesIn(folder.id)) {
      final written = await library.writeStrategy(
        strategy,
        exportDirectory,
      );
      exportState.strategies.add(
        ArchiveStrategyEntry(
          name: written.name,
          archivePath: normalizeArchivePath(path.posix.join(
            currentArchivePath,
            path.basename(written.path),
          )),
          folderManifestId: manifestId,
        ),
      );
    }

    for (final subFolder in library.foldersIn(folder.id)) {
      final childDirectory = await _createUniqueChildDirectory(
        parentDirectory: exportDirectory,
        desiredName: subFolder.name,
      );
      final childArchivePath = normalizeArchivePath(path.posix.join(
        currentArchivePath,
        path.basename(childDirectory.path),
      ));
      await _writeFolderArchive(
        library: library,
        folder: subFolder,
        exportDirectory: childDirectory,
        exportState: exportState,
        parentManifestId: manifestId,
        currentArchivePath: childArchivePath,
      );
    }
  }

  ArchiveGlobals _buildLibraryGlobals() {
    final profiles = Hive.box<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox)
        .values
        .map(
          (profile) => ArchiveThemeProfileEntry(
            id: profile.id,
            name: profile.name,
            palette: profile.palette,
            isBuiltIn: profile.isBuiltIn,
          ),
        )
        .toList(growable: false);
    final appPreferences =
        Hive.box<AppPreferences>(HiveBoxNames.appPreferencesBox)
            .get(MapThemeProfilesProvider.appPreferencesSingletonKey);
    final favoriteAgents = Hive.box<bool>(HiveBoxNames.favoriteAgentsBox)
        .keys
        .whereType<String>()
        .toList()
      ..sort();

    return ArchiveGlobals(
      themeProfiles: profiles,
      defaultThemeProfileIdForNewStrategies:
          appPreferences?.defaultThemeProfileIdForNewStrategies,
      showSpawnBarrier: appPreferences?.showSpawnBarrier,
      showUltOrbs: appPreferences?.showUltOrbs,
      showRegionNames: appPreferences?.showRegionNames,
      backgroundDotOpacity: appPreferences?.backgroundDotOpacity,
      viewConeOpacity: appPreferences?.viewConeOpacity,
      customColorValues: appPreferences?.customColorValues ?? const [],
      favoriteAgents: favoriteAgents,
    );
  }

  Future<void> _writeArchiveManifest({
    required _ArchiveExportState exportState,
    required ArchiveType archiveType,
    ArchiveGlobals? globals,
  }) async {
    final manifest = ArchiveManifest(
      schemaVersion: archiveManifestSchemaVersion,
      archiveType: archiveType,
      exportedAt: DateTime.now().toUtc(),
      appVersionNumber: Settings.versionNumber,
      folders: exportState.folders,
      strategies: exportState.strategies,
      globals: globals,
    );

    final manifestFile = File(
      path.join(exportState.rootDirectory.path, archiveMetadataFileName),
    );
    await manifestFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(manifest.toJson()),
    );
  }

  MapThemePalette _resolveThemePaletteForExport(StrategyData strategy) {
    if (strategy.themeOverridePalette != null) {
      return strategy.themeOverridePalette!;
    }

    final profiles =
        Hive.box<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
    final assignedProfile = strategy.themeProfileId == null
        ? null
        : profiles.get(strategy.themeProfileId!);
    if (assignedProfile != null) {
      return assignedProfile.palette;
    }

    return MapThemeProfilesProvider.immutableDefaultPalette;
  }

  Future<String> zipStrategy({
    required String id,
    Directory? saveDir,
    String? outputFilePath,
  }) async {
    if (LocalLibrary.source case LibraryNotOpened() || NoLocalLibrary()) {
      throw const LibraryNotOpenedExport();
    }
    final StrategyData? strategy =
        await ref.read(exportStrategyReadsProvider).read(id);
    if (strategy == null) {
      log("Couldn't find strategy to export");
      throw StateError("Couldn't find strategy to export");
    }
    return zipStrategyData(
      strategy: strategy,
      saveDir: saveDir,
      outputFilePath: outputFilePath,
    );
  }

  Future<String> zipStrategyData({
    required StrategyData strategy,
    Directory? saveDir,
    String? outputFilePath,
  }) async {
    final payload = {
      'versionNumber': '${Settings.versionNumber}',
      'mapData': '${Maps.mapNames[strategy.mapData]}',
      'themePalette': _resolveThemePaletteForExport(strategy).toJson(),
      if (strategy.themeProfileId != null)
        'themeProfileId': strategy.themeProfileId,
      'pages': strategy.pages.map((page) => page.toJson(strategy.id)).toList(),
    };
    final data = jsonEncode(payload);

    final sanitizedStrategyName = sanitizeStrategyFileName(strategy.name);

    late final String outPath;
    late final String archiveBase;
    if (outputFilePath != null) {
      outPath = outputFilePath;
      archiveBase = path.basenameWithoutExtension(outPath);
    } else {
      final base = sanitizedStrategyName;
      var candidate = base;
      var index = 1;
      while (File(path.join(saveDir!.path, '$candidate.ica')).existsSync()) {
        candidate = '${base}_$index';
        index++;
      }
      archiveBase = candidate;
      outPath = path.join(saveDir.path, '$archiveBase.ica');
    }

    final supportDirectory =
        await _getApplicationSupportDirectoryOrSystemTemp();
    final customDirectory =
        Directory(strategyFolderPath(supportDirectory.path, strategy.id));
    final imagesDirectory =
        Directory(path.join(customDirectory.path, 'images'));
    await imagesDirectory.create(recursive: true);

    await zipStrategyExport(
      outPath,
      imagesPath: imagesDirectory.path,
      json: (name: '$archiveBase.json', bytes: utf8.encode(data)),
    );
    return outPath;
  }

  Future<void> _ensureRemoteAssetsCached(
    RemoteFullStrategySnapshot snapshot,
  ) async {
    final strategyId = snapshot.header.publicId;
    final assetIds = <String>{};
    for (final fullPage in snapshot.pages) {
      final page = fullPage.page;
      for (final element
          in snapshot.elementsByPage[page.publicId] ?? const []) {
        if (element.deleted || element.elementType != 'image') {
          continue;
        }
        // The picture it shows (PlacedImage.pictureId).
        final assetId = cloudPayloadData(element.payload)['assetId'];
        assetIds.add(
          assetId is String && assetId.isNotEmpty ? assetId : element.publicId,
        );
      }

      final lineups = lineUpGraphFromRemoteLineups(
        snapshot.lineupsByPage[page.publicId] ?? const [],
      );
      for (final link in lineups.links) {
        for (final image in link.images) {
          assetIds.add(image.id);
        }
      }
    }

    final cacheNotifier = ref.read(cloudMediaCacheProvider.notifier);
    final cached = await cacheNotifier.ensureAssetIdsCached(
      strategyId: strategyId,
      strategyPublicId: strategyId,
      assetsById: snapshot.assetsById,
      assetIds: assetIds,
    );
    if (!cached) {
      throw const _ImagesNotCached();
    }
  }

  /// Writes the server's copy of [strategyId] as an .ica, once this device
  /// has sent it everything the user did. Throws [CloudWorkNotSent] when
  /// that work has not landed (see [sendCloudWork]).
  Future<bool> exportCloudStrategy(String strategyId) async {
    final sameAccount = await sendCloudWork(ref.read, strategyId: strategyId);
    // A reader here through a link (a Community post, or a view link) reads
    // with its token: they have no access of their own.
    final linkView = ref.read(shareLinkViewProvider);
    final snapshot = await ref
        .read(convexStrategyRepositoryProvider)
        .fetchFullSnapshot(
          strategyId,
          shareToken: linkView?.strategyPublicId == strategyId
              ? linkView!.token
              : null,
        );
    // Read as the account whose work was waited on, or not written.
    sameAccount();
    await _ensureRemoteAssetsCached(snapshot);
    final strategy = strategyDataFromRemoteSnapshot(snapshot);
    final outputFile = await chooseExportPath(
      ref.read(l10nProvider),
      '${sanitizeStrategyFileName(strategy.name)}.ica',
    );
    if (outputFile == null) return false;
    await zipStrategyData(strategy: strategy, outputFilePath: outputFile);
    return true;
  }

  /// Copies a Community post into this computer's library, for a reader
  /// with no account: the post's copy read through its token, written as an
  /// .ica and imported, the same way every export comes home. The reader
  /// must be viewing the post (shareLinkViewProvider), which is what lets
  /// its pictures be fetched.
  Future<void> importCommunityPost({
    required String strategyPublicId,
    required String shareToken,
    required String title,
  }) async {
    final snapshot = await ref
        .read(convexStrategyRepositoryProvider)
        .fetchFullSnapshot(strategyPublicId, shareToken: shareToken);
    await _ensureRemoteAssetsCached(snapshot);
    final strategy = strategyDataFromRemoteSnapshot(snapshot);
    final directory = await Directory.systemTemp.createTemp('icarus-post-');
    try {
      final file = path.join(
        directory.path,
        '${sanitizeStrategyFileName(title)}.ica',
      );
      await zipStrategyData(strategy: strategy, outputFilePath: file);
      await _importFile(file: XFile(file), targetFolderId: null);
    } finally {
      await directory.delete(recursive: true);
    }
  }

  Future<void> exportFile(String id) async {
    await ref.read(strategyProvider.notifier).forceSaveNow(id);

    final AppLocalizations l10n = ref.read(l10nProvider);
    final outputFile = await chooseExportPath(
      l10n,
      '${sanitizeStrategyFileName(ref.read(strategyProvider).strategyName ?? l10n.importExportDefaultStrategyFileName)}.ica',
    );

    if (outputFile == null) return;
    await zipStrategy(id: id, outputFilePath: outputFile);
  }

  static StrategyData strategyDataFromRemoteSnapshot(
    RemoteFullStrategySnapshot snapshot,
  ) {
    final pages = <StrategyPage>[];
    final mapValue = Maps.mapNames.entries
        .where((entry) => entry.value == snapshot.header.mapData)
        .map((entry) => entry.key)
        .first;

    final orderedPages = [...snapshot.pages]
      ..sortBySortIndex((item) => item.page.sortIndex);
    for (final fullPage in orderedPages) {
      final remotePage = fullPage.page;
      final elements = snapshot.elementsByPage[remotePage.publicId] ?? const [];
      final lineups = snapshot.lineupsByPage[remotePage.publicId] ?? const [];
      final drawingData = <DrawingElement>[];
      final agentData = <PlacedAgentNode>[];
      final abilityData = <PlacedAbility>[];
      final textData = <PlacedText>[];
      final imageData = <PlacedImage>[];
      final utilityData = <PlacedUtility>[];

      for (final element in elements) {
        if (element.deleted) continue;
        final payload = element.decodedPayload();
        try {
          switch (element.elementType) {
            case 'drawing':
              drawingData.addAll(StrategyPage.drawingsFromJson(
                [payload],
                strategyName: snapshot.header.name,
                pageName: remotePage.name,
              ));
              break;
            case 'agent':
              agentData.add(PlacedAgentNode.fromJson(payload));
              break;
            case 'ability':
              abilityData.add(PlacedAbility.fromJson(payload));
              break;
            case 'text':
              textData.add(PlacedText.fromJson(payload));
              break;
            case 'image':
              imageData.add(PlacedImage.fromJson(payload));
              break;
            case 'utility':
              utilityData.add(PlacedUtility.fromJson(payload));
              break;
            default:
              throw FormatException(
                'Unsupported cloud element type: ${element.elementType}',
              );
          }
        } on UnreadableDrawing {
          rethrow;
        } catch (error, stackTrace) {
          Error.throwWithStackTrace(
            FormatException(
              'Cloud element ${element.publicId} could not be exported: $error',
            ),
            stackTrace,
          );
        }
      }

      final lineUpGraph = lineUpGraphFromRemoteLineups(lineups);

      StrategySettings settings = StrategySettings();
      final settingsPayload = fullPage.content.settings;
      if (settingsPayload != null && settingsPayload.isNotEmpty) {
        try {
          settings = StrategySettings.fromJson(settingsPayload);
        } catch (error, stackTrace) {
          Error.throwWithStackTrace(
            FormatException(
              'Cloud page ${remotePage.publicId} settings could not be '
              'exported: $error',
            ),
            stackTrace,
          );
        }
      }

      pages.add(
        StrategyPage(
          id: remotePage.publicId,
          name: remotePage.name,
          isAutoNamed: remotePage.isAutoNamed,
          drawingData: drawingData,
          agentData: agentData,
          abilityData: abilityData,
          textData: textData,
          imageData: imageData,
          utilityData: utilityData,
          sortIndex: remotePage.sortIndex,
          isAttack: remotePage.isAttack,
          settings: settings,
          lineUpOrigins: lineUpGraph.origins,
          lineUpLandings: lineUpGraph.landings,
          lineUpLinks: lineUpGraph.links,
        ),
      );
    }

    MapThemePalette? overridePalette;
    final rawPalette = snapshot.header.themeOverridePalette;
    if (rawPalette != null && rawPalette.isNotEmpty) {
      try {
        overridePalette = MapThemePalette.fromJson(rawPalette);
      } catch (error, stackTrace) {
        Error.throwWithStackTrace(
          FormatException(
            'Cloud strategy ${snapshot.header.publicId} theme could not be '
            'exported: $error',
          ),
          stackTrace,
        );
      }
    }

    return StrategyData(
      id: snapshot.header.publicId,
      name: snapshot.header.name,
      mapData: mapValue,
      versionNumber: Settings.versionNumber,
      lastEdited: snapshot.header.updatedAt,
      createdAt: snapshot.header.createdAt,
      folderID: null,
      themeProfileId: snapshot.header.themeProfileId,
      themeOverridePalette: overridePalette,
      pages: pages,
    );
  }
}
