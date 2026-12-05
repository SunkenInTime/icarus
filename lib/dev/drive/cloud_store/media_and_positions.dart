part of '../drive_cloud_store.dart';

Future<String> waitStoreItemAhead(
  ProviderContainer c,
  String itemId,
  Duration within,
) async {
  final owner = c.read(storeOwnedProvider);
  final page = c.read(strategyPageSessionProvider).activePageId;
  if (owner == null || page == null) {
    throw StateError('no store-owned page is shown');
  }
  final key = EntitySyncKey.element(page, itemId);
  final until = DateTime.now().add(within);
  while (true) {
    final read = await owner.store.readPage(owner.strategyId, page);
    final drawn = c.read(activePageLiveSyncProvider.notifier).hydratedBase(key);
    final stored = switch (read) {
      Found(:final value) => [
          for (final row in value.elements)
            if (row case ReadableElementRow(:final revision)
                when row.publicId == itemId)
              revision,
        ].firstOrNull,
      _ => null,
    };
    if (drawn != null && stored != null && stored > drawn.revision) {
      return 'CLOUDSTORE the store holds $itemId at revision $stored; the '
          'canvas drew it at ${drawn.revision}';
    }
    if (DateTime.now().isAfter(until)) {
      throw StateError('the store did not move past the canvas\'s $itemId '
          'within ${within.inSeconds} s: canvas ${drawn?.revision}, store '
          '$stored');
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

Future<String> exportCloudIca(ProviderContainer c) async {
  final open = c.read(strategyProvider).strategyId;
  if (open == null) throw StateError('no strategy is open');
  final watch = Stopwatch()..start();
  if (!await c.read(cloudStrategyExporterProvider)(open)) {
    throw StateError('the export of $open wrote no file');
  }
  return 'CLOUDSTORE exported $open as .ica after '
      '${watch.elapsedMilliseconds} ms';
}

Future<String> waitPositions(
  ProviderContainer c,
  String positionsJson,
  Duration within,
) async {
  final written = (jsonDecode(positionsJson) as Map).cast<String, Object?>();
  final watch = Stopwatch()..start();
  List<String> wrong() {
    final onPage = {
      ...placedPositions(c),
    };
    return [
      for (final MapEntry(key: id, value: at) in written.entries)
        switch ((at, onPage[id])) {
          ([final num dx, final num dy], final now?)
              when (now - Offset(dx.toDouble(), dy.toDouble())).distance <
                  0.5 =>
            null,
          ([final num dx, final num dy], final now) =>
            '$id: written at ($dx, $dy), now ${now == null ? 'not on the page' : '(${now.dx}, ${now.dy})'}',
          _ => '$id: $at is not a position',
        },
    ].nonNulls.toList();
  }

  while (wrong().isNotEmpty) {
    if (watch.elapsed > within) throw StateError(wrong().join('; '));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return 'CLOUDSTORE every agent written is where it was written after '
      '${watch.elapsedMilliseconds} ms';
}

Future<String> expectIcaPositions(String icaPath, String positionsJson) async {
  final written = (jsonDecode(positionsJson) as Map).cast<String, Object?>();
  final archive = ZipDecoder().decodeBytes(await File(icaPath).readAsBytes());
  final strategy = archive.files.firstWhere(
    (file) => file.isFile && file.name.endsWith('.json'),
    orElse: () => throw StateError('$icaPath holds no strategy'),
  );
  final found = <String, Offset>{};
  void walk(Object? node) {
    switch (node) {
      case {
            'id': final String id,
            'position': {'dx': final num dx, 'dy': final num dy}
          }
          when written.containsKey(id):
        found[id] = Offset(dx.toDouble(), dy.toDouble());
      case {
            'id': final String id,
            'agent': {'position': {'dx': final num dx, 'dy': final num dy}}
          }
          when written.containsKey(id):
        found[id] = Offset(dx.toDouble(), dy.toDouble());
      case final Map<String, Object?> map:
        map.values.forEach(walk);
      case final List<Object?> list:
        list.forEach(walk);
    }
  }

  walk(jsonDecode(utf8.decode(strategy.content as List<int>)));
  String? wrongAt(String id, Object? at) => switch (at) {
        [final num dx, final num dy] => switch (found[id]) {
            final inFile?
                when (inFile - Offset(dx.toDouble(), dy.toDouble())).distance <
                    0.5 =>
              null,
            final inFile =>
              '$id: on the canvas at ($dx, $dy), in the file at $inFile',
          },
        _ => '$id: $at is not a position',
      };
  final wrong = [
    for (final MapEntry(key: id, value: at) in written.entries)
      if (wrongAt(id, at) case final why?) why,
  ];
  if (wrong.isNotEmpty) throw StateError(wrong.join('; '));
  return 'CLOUDSTORE $icaPath holds ${found.length} item(s) where the canvas '
      'had them';
}

final _containerRef = Provider<Ref>((ref) => ref);

List<StrategyImageKey> _picturesShown(ProviderContainer c) => [
      for (final image in c.read(placedImageProvider).images)
        (id: image.pictureId, fileExtension: image.fileExtension),
      for (final link in c.read(lineUpProvider).links)
        for (final image in link.images)
          (id: image.id, fileExtension: image.fileExtension),
    ];

String uploadsQueued(ProviderContainer c, String when) {
  final jobs = c.read(cloudMediaUploadQueueProvider).jobs;
  return 'UPLOADS ${jobs.length} queued $when: ${[
    for (final job in jobs)
      '${job.assetPublicId} saved=${job.referenceDurable} '
          'failed=${job.isFailed}',
  ].join(', ')}';
}

Future<String> expectUploadsQueued(
  ProviderContainer c,
  int count,
  Duration within,
) async {
  final until = DateTime.now().add(within);
  int queued() => c.read(cloudMediaUploadQueueProvider).jobs.length;
  while (queued() != count && DateTime.now().isBefore(until)) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  final words = uploadsQueued(c, 'after ${within.inSeconds} s at most');
  if (queued() != count) throw StateError('$words; expected $count');
  return words;
}

Future<String> expectPicturesServed(
  ProviderContainer c, {
  required bool drawn,
  required Duration within,
}) async {
  final open = c.read(strategyProvider).strategyId;
  if (open == null) throw StateError('no strategy is open');
  final repository = c.read(convexStrategyRepositoryProvider);
  final watch = Stopwatch()..start();
  while (true) {
    final pictures = _picturesShown(c);
    final missing = <String>[];
    for (final picture in pictures) {
      final url = await repository.getImageAssetUrl(
        strategyPublicId: open,
        assetPublicId: picture.id,
      );
      final source = readStrategyImageSourceOf(c.read(_containerRef), picture);
      if (url == null || url.isEmpty) {
        missing.add('${picture.id}: the server serves no picture');
      } else if (drawn &&
          source is! RemoteImageUrl &&
          source is! LocalImageFile) {
        missing.add('${picture.id}: drawn from ${source.runtimeType}');
      }
    }
    if (pictures.isNotEmpty && missing.isEmpty) {
      return 'CLOUDSTORE the server serves every picture on the page'
          '${drawn ? ', each drawn' : ''}: '
          '${[for (final picture in pictures) picture.id]} after '
          '${watch.elapsedMilliseconds} ms';
    }
    if (watch.elapsed > within) {
      throw StateError(
          pictures.isEmpty ? 'no picture is on the page' : missing.join('; '));
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
}
