import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:icarus/strategy/remote_page_merge.dart';
import 'package:icarus/const/default_placement.dart';
import 'package:icarus/const/image_scale_policy.dart';
import 'package:icarus/const/loaded_media.dart';
import 'package:icarus/collab/pending_media_bytes_store.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/media_bytes_source.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/services/image_file_name.dart';
import 'package:icarus/services/strategy_folders.dart';
import 'package:image/image.dart' as img;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/config/drive_build.dart';
import 'package:icarus/providers/interrupted_placement.dart';
import 'package:icarus/providers/action_history_models.dart';
import 'package:icarus/providers/placement_center_provider.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/open_seen.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

final placedImageProvider =
    NotifierProvider<PlacedImageProvider, ImageState>(PlacedImageProvider.new);

/// Whether a picture added to the open strategy has somewhere to live: a file
/// on this device, or the cloud. A web visitor's local strategy has neither.
final openStrategyKeepsImagesProvider = Provider<bool>(
  (ref) =>
      ref.watch(imageFilesOnDeviceProvider) ||
      ref.watch(strategyProvider.select((open) => open.source)) !=
          StrategySource.local,
);

class ImageState {
  ImageState({
    required this.images,
  });

  final List<PlacedImage> images;

  ImageState copyWith({
    List<PlacedImage>? images,
  }) {
    return ImageState(
      images: images ?? this.images,
    );
  }
}

class PlacedImageProvider extends Notifier<ImageState> {
  List<PlacedImage> poppedImages = [];

  @override
  ImageState build() {
    return ImageState(
      images: [],
    );
  }

  Future<void> deleteUnusedImages(
      String strategyID, List<String> localImages) async {
    final fileIDs = localImages.toSet();

    if (kIsWeb) return;
    final directory = await strategyFoldersRoot();

    final customDirectory =
        Directory(strategyFolderPath(directory.path, strategyID));

    if (!await customDirectory.exists()) return;

    final filePath = path.join(customDirectory.path, 'images');

    final imagesDirectory = Directory(filePath);
    if (!await imagesDirectory.exists()) {
      await imagesDirectory.create(recursive: true);
      return;
    }

    List<FileSystemEntity> files = imagesDirectory.listSync();

    for (FileSystemEntity entity in files) {
      if (entity is File) {
        String fileName = path.basenameWithoutExtension(entity.path);
        if (!fileIDs.contains(fileName)) {
          try {
            await entity.delete();
          } catch (e, stackTrace) {
            AppErrorReporter.reportError(
              'Failed to delete unused image: $e',
              error: e,
              stackTrace: stackTrace,
            );
          }
        }
      }
    }
  }

  /// The picture's width over its height, read from its header: the
  /// pixels are never decoded (except on web, which decodes to read it).
  Future<double> getImageAspectRatio(Uint8List imageData) async {
    late final double aspectRatio;
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(imageData),
      getTargetSize: (width, height) {
        aspectRatio = width / height;
        return const ui.TargetImageSize();
      },
    );
    codec.dispose();
    return aspectRatio;
  }

  /// Puts a picture in the middle of what's on screen, at the width a new
  /// picture has. Returns false when [imageBytes] aren't a picture format
  /// Icarus can keep.
  Future<bool> addImageOnScreen(
    Uint8List imageBytes, {
    required PageSeen asked,
    int? tagColorValue,
  }) async {
    final fileExtension = PlacedImageSerializer.detectImageFormat(imageBytes);
    if (fileExtension == null) return false;
    final aspectRatio = await getImageAspectRatio(imageBytes);
    const width = 200.0;
    await addImage(
      imageBytes: imageBytes,
      asked: asked,
      fileExtension: fileExtension,
      aspectRatio: aspectRatio,
      position: DefaultPlacement.topLeftFromVirtualAnchor(
        viewportCenter: ref.read(placementCenterProvider),
        anchorVirtual: Offset(width / 2, width / aspectRatio / 2),
      ),
      tagColorValue: tagColorValue,
    );
    return true;
  }

  Future<bool> addImage(
      {required Uint8List imageBytes,
      required PageSeen asked,
      required String fileExtension,
      Offset? position,
      double? aspectRatio,
      int? tagColorValue}) async {
    bool left() => !asked.isNow(
          ref.container.read(strategyProvider.notifier).pageAskedOnNow(),
        );
    if (left()) {
      _sayPageChanged();
      return false;
    }
    if (!ref.canEditPages) return true;
    final OpenSeen(:strategyId, source: strategySource) = asked.open;
    final imageID = const Uuid().v4();
    AppErrorReporter.reportInfo(
      'Image add requested: image=$imageID strategy=$strategyId '
      'source=${strategySource?.name ?? 'unknown'} extension=$fileExtension '
      'bytes=${imageBytes.length}',
      source: 'cloud_media.image_provider',
    );

    try {
      await saveSecureImage(
        imageBytes,
        imageID,
        fileExtension,
        strategyId: strategyId,
      );
    } on MediaTooLargeException catch (error) {
      Settings.showToast(
        message: error.userMessage(ref.read(l10nProvider)),
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
      return true;
    }
    AppErrorReporter.reportInfo(
      'Image saved locally: image=$imageID strategy=$strategyId '
      'extension=$fileExtension bytes=${imageBytes.length}',
      source: 'cloud_media.image_provider',
    );

    final effectiveAspectRatio =
        aspectRatio ?? await getImageAspectRatio(imageBytes);
    final placedImage = PlacedImage(
      fileExtension: fileExtension,
      position: position ?? const Offset(500, 500),
      id: imageID,
      aspectRatio: effectiveAspectRatio,
      scale: ImageScalePolicy.defaultWidth,
      sizeVersion: worldSizedMediaVersion,
      tagColorValue: tagColorValue,
    );
    // Access can drop while the image is read: nothing is uploaded then.
    final leftWhileSaving = left();
    if (leftWhileSaving || !ref.canEditPages) {
      if (leftWhileSaving) _sayPageChanged();
      await discardUnplaced(imageID, fileExtension, strategyId);
      return !leftWhileSaving;
    }

    if (strategySource == StrategySource.cloud && strategyId != null) {
      AppErrorReporter.reportInfo(
        'Image enqueueing cloud upload: image=${placedImage.id} '
        'strategy=$strategyId extension=$fileExtension',
        source: 'cloud_media.image_provider',
      );
      await ref
          .read(cloudMediaUploadQueueProvider.notifier)
          .enqueuePlacedImageUpload(
            strategyPublicId: strategyId,
            imagePublicId: placedImage.id,
            fileExtension: fileExtension,
            width: null,
            height: null,
          );
      // Access can drop while the upload is staged too: then the upload
      // goes and the image is not placed.
      final leftWhileStaging = left();
      if (leftWhileStaging || !ref.canEditPages) {
        if (leftWhileStaging) _sayPageChanged();
        await discardUnplaced(imageID, fileExtension, strategyId);
        return !leftWhileStaging;
      }
      if (driveBuild && InterruptedPlacement.taken()) return true;
    }

    final action = UserAction(
      type: ActionType.addition,
      id: placedImage.id,
      group: ActionGroup.image,
      objectDelta: ObjectHistoryDelta(
        after: ActionObjectState.image(placedImage),
      ),
    );

    ref.read(actionProvider.notifier).addAction(action);

    state = state.copyWith(images: [...state.images, placedImage]);
    AppErrorReporter.reportInfo(
      'Image visible in editor: image=$imageID strategy=$strategyId '
      'source=${strategySource?.name ?? 'unknown'}',
      source: 'cloud_media.image_provider',
    );

    if (strategySource == StrategySource.cloud && strategyId != null) {
      await ref
          .read(cloudMediaUploadQueueProvider.notifier)
          .commitStagedMediaReferences(
        strategyPublicId: strategyId,
        assetPublicIds: [placedImage.id],
      );
    }
    return true;
  }

  void _sayPageChanged() => Settings.showToast(
        message: ref.read(l10nProvider).pictureNotAddedPageChanged,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );

  Future<void> discardUnplaced(
    String imageId,
    String fileExtension,
    String? strategyId,
  ) async {
    await ref
        .read(cloudMediaUploadQueueProvider.notifier)
        .discardStagedUpload(imageId);
    final uploadKept = ref
        .read(cloudMediaUploadQueueProvider)
        .jobs
        .any((job) => job.assetPublicId == imageId);
    if (!uploadKept) {
      await discardDraftImage(imageId: imageId, strategyId: strategyId);
    }
    if (strategyId == null || !ref.read(imageFilesOnDeviceProvider)) return;
    try {
      final file = await getImageFile(
        strategyID: strategyId,
        imageID: imageId,
        fileExtension: fileExtension,
      );
      if (await file.exists()) await file.delete();
    } on FileSystemException catch (error, stackTrace) {
      AppErrorReporter.reportError(
        'Could not delete a picture that was not placed: $error',
        error: error,
        stackTrace: stackTrace,
        source: 'image_provider.discard_unplaced',
        promptUser: false,
      );
    }
  }

  /// Places [image], a copy whose picture is already saved where this
  /// strategy keeps its pictures (a paste), as an undoable addition.
  void addImageCopy(PlacedImage image) {
    if (!ref.canEditPages) return;
    ref.read(actionProvider.notifier).addAction(
          UserAction(
            type: ActionType.addition,
            id: image.id,
            group: ActionGroup.image,
            objectDelta: ObjectHistoryDelta(
              after: ActionObjectState.image(image),
            ),
          ),
        );
    state = state.copyWith(images: [...state.images, image]);
  }

  void removeImageAsAction(String id) {
    if (!ref.canEditPages) return;
    final index = PlacedWidget.getIndexByID(id, state.images);
    if (index < 0) return;

    ref.read(actionProvider.notifier).addAction(
          UserAction(
            type: ActionType.deletion,
            id: id,
            group: ActionGroup.image,
            objectDelta: ObjectHistoryDelta(
              before: ActionObjectState.image(state.images[index]),
            ),
          ),
        );
    removeImage(id);
  }

  void removeImage(String id) {
    if (!ref.canEditPages) return;
    final newImages = [...state.images];
    final index = PlacedWidget.getIndexByID(id, newImages);

    if (index < 0) return;
    final removedImage = newImages.removeAt(index);
    poppedImages.removeWhere((item) => item.id == id);
    poppedImages.add(clonePlacedImage(removedImage));

    state = state.copyWith(images: newImages);
  }

  void updatePosition(Offset position, String id) {
    if (!ref.canEditPages) return;
    final newImages = [...state.images];
    final index = PlacedWidget.getIndexByID(id, newImages);

    if (index < 0) return;
    final before = ActionObjectState.image(newImages[index]);
    newImages[index].updatePosition(position);

    final temp = newImages.removeAt(index);

    final action = UserAction(
      type: ActionType.edit,
      id: id,
      group: ActionGroup.image,
      objectDelta: ObjectHistoryDelta(
        before: before,
        after: ActionObjectState.image(temp),
      ),
    );
    ref.read(actionProvider.notifier).addAction(action);

    state = state.copyWith(images: [...newImages, temp]);
  }

  void setCaption(String id, String caption) {
    if (!ref.canEditPages) return;
    final newImages = [...state.images];
    final index = PlacedWidget.getIndexByID(id, newImages);
    if (index < 0 || (newImages[index].caption ?? '') == caption) return;
    // Written empty before the snapshot, so undoing a first caption sends "":
    // a write that left the field out would keep it on the server.
    final item = newImages[index]..caption ??= '';
    final before = ActionObjectState.image(item);
    item.caption = caption;
    ref.read(actionProvider.notifier).addAction(
          UserAction(
            type: ActionType.edit,
            id: id,
            group: ActionGroup.image,
            objectDelta: ObjectHistoryDelta(
              before: before,
              after: ActionObjectState.image(item),
            ),
          ),
        );
    state = state.copyWith(images: newImages);
  }

  void updateTagColor(String id, int? colorValue) {
    if (!ref.canEditPages) return;
    final newImages = [...state.images];
    final index = PlacedWidget.getIndexByID(id, newImages);
    if (index < 0 || newImages[index].tagColorValue == colorValue) return;
    final item = newImages[index];
    final before = ActionObjectState.image(item);
    item.updateTagColor(colorValue);
    ref.read(actionProvider.notifier).addAction(
          UserAction(
            type: ActionType.edit,
            id: id,
            group: ActionGroup.image,
            objectDelta: ObjectHistoryDelta(
              before: before,
              after: ActionObjectState.image(item),
            ),
          ),
        );
    state = state.copyWith(images: newImages);
  }

  void undoAction(UserAction action) {
    final delta = action.objectDelta;
    if (delta == null) {
      switch (action.type) {
        case ActionType.addition:
          removeImage(action.id);
          return;
        case ActionType.deletion:
          if (poppedImages.isEmpty) return;
          _upsertImage(clonePlacedImage(poppedImages.removeLast()));
          return;
        case ActionType.edit:
          final index = PlacedWidget.getIndexByID(action.id, state.images);
          if (index < 0) return;
          final newImages = [...state.images];
          newImages[index].undoAction();
          state = state.copyWith(images: newImages);
          return;
        case ActionType.bulkDeletion:
        case ActionType.transaction:
          return;
      }
    }
    switch (action.type) {
      case ActionType.addition:
        removeImage(action.id);
        return;
      case ActionType.deletion:
        final before = delta.before?.image;
        if (before == null) {
          return;
        }
        _upsertImage(clonePlacedImage(before));
        return;
      case ActionType.edit:
        _writeEdit(action.id, delta.undoOnto);
        return;
      case ActionType.bulkDeletion:
      case ActionType.transaction:
        return;
    }
  }

  void redoAction(UserAction action) {
    final delta = action.objectDelta;
    if (delta == null) {
      switch (action.type) {
        case ActionType.addition:
          if (poppedImages.isEmpty) return;
          _upsertImage(clonePlacedImage(poppedImages.removeLast()));
          return;
        case ActionType.deletion:
          removeImage(action.id);
          return;
        case ActionType.edit:
          final index = PlacedWidget.getIndexByID(action.id, state.images);
          if (index < 0) return;
          final newImages = [...state.images];
          newImages[index].redoAction();
          state = state.copyWith(images: newImages);
          return;
        case ActionType.bulkDeletion:
        case ActionType.transaction:
          return;
      }
    }
    switch (action.type) {
      case ActionType.addition:
        final after = delta.after?.image;
        if (after == null) return;
        _upsertImage(clonePlacedImage(after));
        return;
      case ActionType.deletion:
        removeImage(action.id);
        return;
      case ActionType.edit:
        _writeEdit(action.id, delta.redoOnto);
        return;
      case ActionType.bulkDeletion:
      case ActionType.transaction:
        return;
    }
  }

  static Future<Directory> getImageFolder(String strategyID) async {
    Directory appSupportDir;
    try {
      appSupportDir = await strategyFoldersRoot();
    } on MissingPluginException {
      appSupportDir = Directory.systemTemp;
    } on MissingPlatformDirectoryException {
      appSupportDir = Directory.systemTemp;
    }

    final Directory customDirectory =
        Directory(strategyFolderPath(appSupportDir.path, strategyID));
    if (!await customDirectory.exists()) {
      await customDirectory.create(recursive: true);
    }

    final Directory imagesDirectory =
        Directory(path.join(customDirectory.path, 'images'));
    if (!await imagesDirectory.exists()) {
      await imagesDirectory.create(recursive: true);
    }

    return imagesDirectory;
  }

  /// Copies the files of [pictures], the pictures a strategy shows, from
  /// [fromStrategyID]'s folder into [toStrategyID]'s. Each strategy keeps its
  /// own files, so a copy that only pointed at the original's would lose them
  /// when the original is deleted. Returns how many of [pictures] had no file
  /// to copy: the original was already missing them.
  static Future<int> copyImageFiles({
    required String fromStrategyID,
    required String toStrategyID,
    required Iterable<({String id, String? fileExtension})> pictures,
  }) async {
    if (kIsWeb) return 0;
    final source = await getImageFolder(fromStrategyID);
    final target = await getImageFolder(toStrategyID);
    var missing = 0;
    for (final picture in pictures.toSet()) {
      // A picture saved before extensions were recorded has none, and its
      // file is the bare id, as the importer writes it.
      final name = imageFileName(picture.id, picture.fileExtension ?? '');
      final file = name == null ? null : File(path.join(source.path, name));
      if (file == null || !await file.exists()) {
        missing++;
        continue;
      }
      await file.copy(path.join(target.path, name!));
    }
    return missing;
  }

  static String buildImageFilePath(
    String imagesDirectoryPath,
    String imageID,
    String fileExtension,
  ) {
    final name = imageFileName(imageID, fileExtension);
    if (name == null) {
      throw UnsafeFileNameException('$imageID$fileExtension');
    }
    return path.join(imagesDirectoryPath, name);
  }

  static Future<File> getImageFile({
    required String strategyID,
    required String imageID,
    required String fileExtension,
  }) async {
    final imageFolder = await getImageFolder(strategyID);
    return File(buildImageFilePath(imageFolder.path, imageID, fileExtension));
  }

  static Future<void> writeImageBytes({
    required Uint8List imageBytes,
    required String strategyID,
    required String imageID,
    required String fileExtension,
  }) async {
    if (kIsWeb) return;
    final file = await getImageFile(
      strategyID: strategyID,
      imageID: imageID,
      fileExtension: fileExtension,
    );
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    await file.writeAsBytes(imageBytes);
  }

  Future<String> toJson(String strategyID) async {
    final List<Map<String, dynamic>> jsonList =
        state.images.map((image) => image.toJson()).toList();

    return jsonEncode(jsonList);
  }

  static String objectToJson(List<PlacedImage> images, String strategyID) {
    final List<Map<String, dynamic>> jsonList =
        images.map((image) => image.toJson()).toList();

    return jsonEncode(jsonList);
  }

  static Future<List<PlacedImage>> fromJson(
      {required String jsonString, required String strategyID}) async {
    final List<dynamic> jsonList = jsonDecode(jsonString);

    final images = jsonList
        .map((json) => PlacedImage.fromJson(json as Map<String, dynamic>))
        .map(loadedImage)
        .toList();

    return images;
  }

  static Future<List<PlacedImage>> legacyFromJson(
      {required String jsonString, required String strategyID}) async {
    final List<dynamic> jsonList = jsonDecode(jsonString);

    final images = await Future.wait(
      jsonList.map((json) => PlacedImageSerializer.fromJson(
          json as Map<String, dynamic>, strategyID)),
    );

    return images.map(loadedImage).toList();
  }

  /// Sets an image's scale and position together: on defense a resize moves
  /// the stored position so the image's on-screen top-left stays put.
  void resize(
    String id, {
    required double scale,
    required Offset position,
    bool amendsLastEdit = false,
  }) {
    if (!ref.canEditPages) return;
    final newState = state.copyWith();
    final index = PlacedWidget.getIndexByID(id, newState.images);
    if (index < 0) return;

    final item = newState.images[index];
    final before = ActionObjectState.image(item);
    item
      ..scale = ImageScalePolicy.clamp(scale)
      ..position = position;
    final after = ActionObjectState.image(item);
    final history = ref.read(actionProvider.notifier);
    if (amendsLastEdit) {
      history.amendLastEdit(after);
    } else {
      history.addAction(
        UserAction(
          type: ActionType.edit,
          id: id,
          group: ActionGroup.image,
          objectDelta: ObjectHistoryDelta(before: before, after: after),
        ),
      );
    }
    state = newState;
  }

  /// Keeps a newly picked image on this device before anything references
  /// it: as a file in the strategy's image folder, or where there are no
  /// image files (web), as pending bytes until it has uploaded.
  /// Throws [MediaTooLargeException], keeping nothing, when the image can
  /// never upload. A local strategy never uploads, so it takes any size.
  Future<void> saveSecureImage(
      Uint8List imageBytes, String imageID, String fileExtenstion,
      {required String? strategyId}) async {
    if (strategyId == null) return;
    final uploads =
        ref.container.read(strategyProvider).source == StrategySource.cloud ||
            !ref.read(imageFilesOnDeviceProvider);
    if (uploads && imageBytes.length > maxCloudImageBytes) {
      throw MediaTooLargeException(imageBytes.length);
    }
    if (!ref.read(imageFilesOnDeviceProvider)) {
      await ref.read(pendingMediaBytesProvider.notifier).put(
            _pendingKey(strategyId: strategyId, imageId: imageID),
            imageBytes,
          );
      return;
    }
    await writeImageBytes(
      imageBytes: imageBytes,
      strategyID: strategyId,
      imageID: imageID,
      fileExtension: fileExtenstion,
    );
  }

  /// Lets go of an image picked for a lineup that will not reference it: the
  /// lineup dialog was dismissed, or the image removed before saving. Where
  /// images are files, the unused file is left for [deleteUnusedImages].
  Future<void> discardDraftImage({
    required String imageId,
    required String? strategyId,
  }) async {
    if (strategyId == null || ref.read(imageFilesOnDeviceProvider)) return;
    await ref
        .read(pendingMediaBytesProvider.notifier)
        .remove(_pendingKey(strategyId: strategyId, imageId: imageId));
  }

  /// Pending bytes belong to the signed-in account, like the upload job.
  PendingMediaKey _pendingKey({
    required String strategyId,
    required String imageId,
  }) {
    final accountId = ref.read(cloudMediaAccountIdProvider);
    if (accountId == null || accountId.isEmpty) {
      throw StateError('Cloud images cannot be kept without an account.');
    }
    return (
      accountId: accountId,
      strategyPublicId: strategyId,
      assetPublicId: imageId,
    );
  }

  static List<PlacedImage> deepCopyWith(List<PlacedImage> images) {
    return images.map((image) => image.copyWith()).toList();
  }

  void fromHive(List<PlacedImage> hiveImages) {
    poppedImages = [];
    state = state.copyWith(
      images: hiveImages.map(loadedImage).toList(),
    );
  }

  /// Takes the server's copy of every item but those [keep] names; see
  /// [mergeRemoteItems].
  void mergeRemote(List<PlacedImage> incoming, bool Function(String id) keep) {
    final merged = mergeRemoteItems(
      current: state.images,
      incoming: incoming.map(loadedImage).toList(),
      idOf: (image) => image.id,
      keep: keep,
      savedForm: (image) => image.toJson(),
    );
    if (identical(merged, state.images)) return;
    state = state.copyWith(images: merged);
  }

  void clearAll() {
    poppedImages = [];
    state = state.copyWith(images: []);
  }

  /// Writes an edit onto the image as it is now. An image that is gone
  /// (a teammate deleted it) stays gone.
  void _writeEdit(
    String id,
    ActionObjectState Function(ActionObjectState current) write,
  ) {
    final index = PlacedWidget.getIndexByID(id, state.images);
    if (index < 0) return;
    _upsertImage(write(ActionObjectState.image(state.images[index])).image!);
  }

  void _upsertImage(PlacedImage image) {
    final newImages = [...state.images];
    final index = PlacedWidget.getIndexByID(image.id, newImages);
    if (index < 0) {
      newImages.add(image);
    } else {
      newImages[index] = image;
    }
    state = state.copyWith(images: newImages);
  }
}

/// A helper class to handle the asynchronous conversion of [PlacedImage].
///
/// Note: Because reading bytes from disk and writing them back is an
/// asynchronous operation, these methods should be called outside the
/// synchronous `toJson`/`fromJson` normally generated by [json_serializable].
class PlacedImageSerializer {
  /// Serializes a [PlacedImage] into a JSON map.
  ///
  /// The [strategyID] is required here to determine the parent folder
  /// where the image is stored.
  static Future<Map<String, dynamic>> toJson(
    PlacedImage image,
    String strategyID,
  ) async {
    final filePath = await _computeFilePath(image, strategyID);

    final file = File(filePath);
    if (!await file.exists()) {
      throw Exception('Image file does not exist at $filePath');
    }
    final Uint8List fileBytes = await file.readAsBytes();

    final serializedBytes = serializeUint8List(fileBytes);

    final Map<String, dynamic> json = image.toJson();

    json['imageBytes'] = serializedBytes;

    return json;
  }

  static Future<PlacedImage> fromJson(
      Map<String, dynamic> json, String strategyID) async {
    if (!json.containsKey('imageBytes') && !json.containsKey("image")) {
      throw Exception('JSON does not contain imageBytes.');
    }
    if (!json.containsKey('imageBytes')) {
      dynamic newImageBytes = json["image"];
      json["imageBytes"] = newImageBytes;
      json.remove("image");
    }

    final serializedBytes = json['imageBytes'];
    final Uint8List imageBytes = deserializeUint8List(serializedBytes);

    if (!json.containsKey('fileExtension')) {
      final String? fileExtension = detectImageFormat(imageBytes);

      json['fileExtension'] = fileExtension;
    }

    final parsedImage = PlacedImage.fromJson(json);
    final placedImage =
        parsedImage.copyWith(scale: ImageScalePolicy.clamp(parsedImage.scale));

    final filePath = await _computeFilePath(placedImage, strategyID);

    final file = File(filePath);
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }

    await file.writeAsBytes(imageBytes);

    return placedImage;
  }

  /// Computes the file path where the image should be stored.
  ///
  /// It uses the application support directory, creates a custom folder based
  /// on [strategyID] and an `images` subfolder, and forms the filename from the
  /// image's picture id ([PlacedImage.pictureId]) and [fileExtension].
  static Future<String> _computeFilePath(
      PlacedImage image, String strategyID) async {
    final imagesDirectory =
        await PlacedImageProvider.getImageFolder(strategyID);
    return PlacedImageProvider.buildImageFilePath(
      imagesDirectory.path,
      image.pictureId,
      image.fileExtension ?? '',
    );
  }

  static String? detectImageFormat(Uint8List bytes) {
    final decoder = img.findDecoderForData(bytes);
    if (decoder == null || !decoder.isValidFile(bytes)) return null;
    if (decoder is img.PngDecoder) {
      return '.png';
    }
    if (decoder is img.JpegDecoder) {
      return '.jpeg';
    }
    if (decoder is img.GifDecoder) {
      return '.gif';
    }
    if (decoder is img.WebPDecoder) {
      return '.webp';
    }
    if (decoder is img.BmpDecoder) {
      return '.bmp';
    }
    return null;
  }
}

dynamic serializeUint8List(Uint8List data) {
  return base64Encode(data);
}

Uint8List deserializeUint8List(dynamic jsonData) {
  if (jsonData is String) {
    return Uint8List.fromList(base64Decode(jsonData));
  }
  throw Exception('Invalid data for Uint8List deserialization.');
}
