import 'package:flutter/foundation.dart';

import 'sightline_model_decode.dart';

Future<Map<String, dynamic>> decodeSightlineModelOffThread(Uint8List gzip) =>
    compute(decodeSightlineModel, gzip);
