import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Magic header for `assets/web_icon_pack.bin` (written by
/// `tool/prepare_web_fonts.dart`).
const List<int> _webIconPackMagic = [0x49, 0x43, 0x50, 0x4B]; // 'ICPK'
const int _webIconPackVersion = 1;

/// Decodes a binary `ICPK` icon pack into an asset-key -> bytes map.
/// Returns an empty map if the bytes are truncated or have a mismatched header.
Map<String, Uint8List> decodeWebIconPack(Uint8List bytes) {
  if (bytes.lengthInBytes < 12) return const {};
  for (var i = 0; i < 4; i++) {
    if (bytes[i] != _webIconPackMagic[i]) return const {};
  }
  final view = ByteData.sublistView(bytes);
  if (view.getUint32(4, Endian.little) != _webIconPackVersion) return const {};
  final count = view.getUint32(8, Endian.little);
  final result = <String, Uint8List>{};
  var offset = 12;
  for (var i = 0; i < count; i++) {
    if (offset + 4 > bytes.lengthInBytes) return const {};
    final keyLen = view.getUint32(offset, Endian.little);
    offset += 4;
    if (offset + keyLen + 4 > bytes.lengthInBytes) return const {};
    final key = utf8.decode(Uint8List.sublistView(bytes, offset, offset + keyLen));
    offset += keyLen;
    final dataLen = view.getUint32(offset, Endian.little);
    offset += 4;
    if (offset + dataLen > bytes.lengthInBytes) return const {};
    result[key] = Uint8List.sublistView(bytes, offset, offset + dataLen);
    offset += dataLen;
  }
  return result;
}

/// The app's assets for anything that shows what arrives: pictures and data
/// that widgets watch. It sits above the app as the `DefaultAssetBundle`, so
/// `Image.asset` already reads through it.
///
/// On web an asset is a network request, so it can fail. A failure leaves a
/// picture blank with a red error, and nothing asks again when the connection
/// returns. A read here doesn't fail. It waits until the asset arrives, and
/// whatever asked for it fills in by itself.
///
/// Code that needs an answer now must not read through this, because it could
/// wait for as long as the user is offline. A page switch needs its routes or
/// it can't finish, so `navigationGeometryProvider` reads through `rootBundle`
/// and handles the failure.
final WaitingAssetBundle appAssets = WaitingAssetBundle();

class WaitingAssetBundle extends CachingAssetBundle {
  /// Time between tries while an asset can't be read. Short enough that it
  /// comes back on its own moments after the connection does.
  static const retryDelay = Duration(seconds: 3);

  /// Relative key of the packed icon bundle emitted by `prepare_web_fonts.dart`
  /// at `build/web/assets/web_icon_pack.bin`.
  static const webIconPackAssetKey = 'web_icon_pack.bin';

  /// Assets whose last try failed and are still being tried.
  final ValueNotifier<Set<String>> missing = ValueNotifier(const {});

  /// SVGs read so far, kept for the whole session so a map or side already
  /// seen can be shown or recolored with no connection. All the app's SVGs
  /// together are a few megabytes. Sightline data isn't kept: it's tens of
  /// megabytes, and its reader waits.
  final Map<String, ByteData> _svgs = {};

  /// Raw bytes unpacked from `web_icon_pack.bin` on web builds, letting all 30
  /// agent portraits, role icons, `eye.webp`, and `spike.svg` resolve from one
  /// HTTP fetch instead of 36 separate requests.
  final Map<String, Uint8List> _packedAssets = {};
  Future<void>? _webIconPackFuture;
  bool _webIconPackLoaded = false;

  final Map<String, Future<ByteData>> _loading = {};

  static bool isPackedIconKey(String key) {
    return key == 'assets/agents/controller.webp' ||
        key == 'assets/agents/duelist.webp' ||
        key == 'assets/agents/initiator.webp' ||
        key == 'assets/agents/sentinel.webp' ||
        key == 'assets/eye.webp' ||
        key == 'assets/spike.svg' ||
        (key.startsWith('assets/agents/') && key.endsWith('/icon.webp'));
  }

  /// Fetches and unpacks `web_icon_pack.bin` once on web builds. Safe to call
  /// repeatedly; falls back silently to per-file loads in dev/test builds that
  /// haven't run `tool/prepare_web_fonts.dart`.
  Future<void> warmWebIconPack() {
    if (!kIsWeb || _webIconPackLoaded) return SynchronousFuture(null);
    return _webIconPackFuture ??= _loadWebIconPack();
  }

  Future<void> _loadWebIconPack() async {
    try {
      final data = await rootBundle.load(webIconPackAssetKey);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final decoded = decodeWebIconPack(bytes);
      for (final entry in decoded.entries) {
        _packedAssets[entry.key] = entry.value;
        if (entry.key.endsWith('.svg')) {
          _svgs[entry.key] = ByteData.sublistView(entry.value);
        }
      }
    } catch (_) {
      // Dev servers and unit tests don't build web_icon_pack.bin; individual
      // asset loads continue to work as before.
    } finally {
      _webIconPackLoaded = true;
    }
  }

  @override
  Future<ByteData> load(String key) {
    final svg = _svgs[key];
    if (svg != null) return SynchronousFuture(svg);
    final packed = _packedAssets[key];
    if (packed != null) return SynchronousFuture(ByteData.sublistView(packed));
    if (_webIconPackFuture != null &&
        !_webIconPackLoaded &&
        isPackedIconKey(key)) {
      return _loadAfterPack(key);
    }
    return _loading[key] ??=
        _untilItArrives(key, rootBundle.load).then((bytes) {
      if (key.endsWith('.svg')) _svgs[key] = bytes;
      return bytes;
    }).whenComplete(() {
      _loading.remove(key);
    });
  }

  Future<ByteData> _loadAfterPack(String key) async {
    await _webIconPackFuture;
    final packed = _packedAssets[key];
    if (packed != null) return ByteData.sublistView(packed);
    return load(key);
  }

  /// `rootBundle`'s own read, which on desktop skips copying the file through
  /// the platform channel. Images ask for this one.
  @override
  Future<ui.ImmutableBuffer> loadBuffer(String key) {
    final packed = _packedAssets[key];
    if (packed != null) return ui.ImmutableBuffer.fromUint8List(packed);
    if (_webIconPackFuture != null &&
        !_webIconPackLoaded &&
        isPackedIconKey(key)) {
      return _loadBufferAfterPack(key);
    }
    return _untilItArrives(key, rootBundle.loadBuffer);
  }

  Future<ui.ImmutableBuffer> _loadBufferAfterPack(String key) async {
    await _webIconPackFuture;
    final packed = _packedAssets[key];
    if (packed != null) return ui.ImmutableBuffer.fromUint8List(packed);
    return _untilItArrives(key, rootBundle.loadBuffer);
  }

  Future<T> _untilItArrives<T>(
    String key,
    Future<T> Function(String key) read,
  ) async {
    while (true) {
      try {
        final result = await read(key);
        if (missing.value.contains(key)) {
          missing.value = {...missing.value}..remove(key);
        }
        return result;
      } catch (error) {
        if (!missing.value.contains(key)) {
          debugPrint('Waiting for asset $key: $error');
          missing.value = {...missing.value, key};
        }
        await Future<void>.delayed(retryDelay);
      }
    }
  }
}
