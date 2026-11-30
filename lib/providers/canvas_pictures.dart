import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/providers/image_provider.dart';

Set<String> picturesOnCanvas(T Function<T>(ProviderListenable<T>) read) => {
      for (final image in read(placedImageProvider).images) image.pictureId,
      for (final link in read(lineUpProvider).links)
        for (final image in link.images) image.id,
    };
