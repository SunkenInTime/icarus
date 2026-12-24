import 'package:flutter/foundation.dart';

import 'sightline_model_decode.dart';

Future<Map<String, dynamic>> decodeModelOffThread(Uint8List gzip,
        {required String meshKey}) =>
    compute(decodeSightlineModel, gzip);
