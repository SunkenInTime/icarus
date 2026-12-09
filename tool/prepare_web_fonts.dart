import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Flutter web downloads every font in FontManifest.json before it draws the
/// first frame, and only asks for them once main.dart.js is running. This
/// shortens that wait in a finished web build, in three steps:
///
/// 1. Drops fonts Icarus never draws at startup from the manifest:
///    - Lucide icon families the compiled app never names.
///    - GeistMono (shadcn_ui draws it only in ShadInputOTP, unused).
///    - Geist weights no Icarus text asks for (keeps 400..800).
///    - Onest (188 KB, only used on the one-time onboarding sunrise screen,
///      which loads it lazily via FontLoader when shown).
///    And aliases `Roboto` to the already-preloaded Geist-Regular.otf so
///    CanvasKit skips its third-party Google Fonts Roboto download at boot.
///
/// 2. Has index.html preload the manifest and every unique font left, so the
///    browser fetches them alongside main.dart.js instead of after it.
///
/// 3. Packs the editor's small startup icons (agent portraits, role icons,
///    eye, spike) into one `assets/web_icon_pack.bin` file so the web app can
///    fetch all of them in a single HTTP request instead of 36 separate ones.
///
/// Usage: dart run tool/prepare_web_fonts.dart build/web
void main(List<String> args) {
  final buildDir = args.single;
  final manifestFile = File('$buildDir/assets/FontManifest.json');
  final indexFile = File('$buildDir/index.html');
  final families = (jsonDecode(manifestFile.readAsStringSync()) as List)
      .cast<Map<String, dynamic>>();
  final compiledApp = File('$buildDir/main.dart.js').readAsStringSync();

  final kept = trimFontManifest(families, compiledApp);
  manifestFile.writeAsStringSync(jsonEncode(kept));
  indexFile.writeAsStringSync(
    addFontPreloads(indexFile.readAsStringSync(), fontAssets(kept)),
  );

  for (final asset in fontAssets(families).difference(fontAssets(kept))) {
    stdout.writeln('Dropped $asset');
  }

  final packedCount = buildWebIconPack(buildDir);
  stdout.writeln('Packed $packedCount icons into assets/web_icon_pack.bin');
}

const _lucidePackage = 'packages/lucide_icons_flutter/';
const _geist = 'packages/shadcn_ui/Geist';
const _geistMono = 'packages/shadcn_ui/GeistMono';
const _onest = 'Onest';
const _roboto = 'Roboto';
const keptGeistWeights = {400, 500, 600, 700, 800};

/// Magic header for `assets/web_icon_pack.bin`. Must match `WaitingAssetBundle`.
const webIconPackMagic = [0x49, 0x43, 0x50, 0x4B]; // 'ICPK'
const webIconPackVersion = 1;

List<Map<String, dynamic>> trimFontManifest(
  List<Map<String, dynamic>> families,
  String compiledApp,
) {
  final kept = <Map<String, dynamic>>[];
  String? geistRegularAsset;
  var hasRoboto = false;
  for (final family in families) {
    final name = family['family'] as String;
    if (name == _geistMono || name == _onest) continue;
    if (name == _roboto) hasRoboto = true;
    if (name.startsWith(_lucidePackage)) {
      final lucideFamily = name.substring(_lucidePackage.length);
      if (!compiledApp.contains('"$lucideFamily"')) continue;
    }
    if (name == _geist) {
      final fonts = [
        for (final font in (family['fonts'] as List).cast<Map>())
          if (keptGeistWeights.contains(font['weight'])) font,
      ];
      final weights = {for (final font in fonts) font['weight']};
      if (weights.length != keptGeistWeights.length) {
        throw StateError(
          'Geist no longer ships weights $keptGeistWeights '
          '(found $weights); check shadcn_ui before trimming it.',
        );
      }
      for (final font in fonts) {
        if (font['weight'] == 400) {
          geistRegularAsset = font['asset'] as String?;
        }
      }
      kept.add({...family, 'fonts': fonts});
      continue;
    }
    kept.add(family);
  }
  // CanvasKit fetches Roboto from fonts.gstatic.com on every cold boot unless
  // FontManifest.json already registers a "Roboto" family. Pointing it at the
  // already-preloaded Geist-Regular saves 62 KB + a third-party RTT.
  if (!hasRoboto && geistRegularAsset != null) {
    kept.add({
      'family': _roboto,
      'fonts': [
        {'asset': geistRegularAsset},
      ],
    });
  }
  return kept;
}

const fontPreloadsMarker = '<!-- prepare_web_fonts preloads -->';

/// Replaces [fontPreloadsMarker] with preloads for the manifest and [fonts].
/// They match how Flutter fetches assets (a same-origin `fetch`), so the
/// browser hands Flutter the preloaded response instead of downloading again.
String addFontPreloads(String indexHtml, Iterable<String> fonts) {
  if (!indexHtml.contains(fontPreloadsMarker)) {
    throw StateError('index.html has no "$fontPreloadsMarker" line.');
  }
  final uniqueFonts = <String>{...fonts};
  final links = [
    for (final path in ['FontManifest.json', ...uniqueFonts])
      '<link rel="preload" href="assets/$path" as="fetch" crossorigin>',
  ];
  return indexHtml.replaceFirst(fontPreloadsMarker, links.join('\n  '));
}

Set<String> fontAssets(List<Map<String, dynamic>> families) {
  return {
    for (final family in families)
      for (final font in (family['fonts'] as List).cast<Map>())
        font['asset'] as String,
  };
}

/// Packs all agent portraits, role icons, eye.webp, and spike.svg into a single
/// binary file at `$buildDir/assets/web_icon_pack.bin` so the web editor can
/// warm every sidebar/canvas icon in one HTTP request.
int buildWebIconPack(String buildDir) {
  final assetsRoot = Directory('$buildDir/assets');
  if (!assetsRoot.existsSync()) return 0;

  final entries = <String, Uint8List>{};
  void addIfExists(String assetKey) {
    final file = File('$buildDir/assets/$assetKey');
    if (file.existsSync()) {
      entries[assetKey] = file.readAsBytesSync();
    }
  }

  for (final key in const [
    'assets/agents/controller.webp',
    'assets/agents/duelist.webp',
    'assets/agents/initiator.webp',
    'assets/agents/sentinel.webp',
    'assets/eye.webp',
    'assets/spike.svg',
  ]) {
    addIfExists(key);
  }

  final agentsDir = Directory('$buildDir/assets/assets/agents');
  if (agentsDir.existsSync()) {
    final dirs = agentsDir.listSync().whereType<Directory>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final dir in dirs) {
      final name = dir.uri.pathSegments.where((s) => s.isNotEmpty).last;
      addIfExists('assets/agents/$name/icon.webp');
    }
  }

  if (entries.isEmpty) return 0;
  final packed = encodeWebIconPack(entries);
  File('$buildDir/assets/web_icon_pack.bin').writeAsBytesSync(packed);
  return entries.length;
}

/// Encodes [entries] into the `ICPK` binary pack format.
Uint8List encodeWebIconPack(Map<String, Uint8List> entries) {
  final builder = BytesBuilder(copy: false);
  builder.add(webIconPackMagic);
  final header = ByteData(8)
    ..setUint32(0, webIconPackVersion, Endian.little)
    ..setUint32(4, entries.length, Endian.little);
  builder.add(header.buffer.asUint8List());

  final sortedKeys = entries.keys.toList()..sort();
  for (final key in sortedKeys) {
    final keyBytes = utf8.encode(key);
    final data = entries[key]!;
    final meta = ByteData(4)..setUint32(0, keyBytes.length, Endian.little);
    builder.add(meta.buffer.asUint8List());
    builder.add(keyBytes);
    final dataLen = ByteData(4)..setUint32(0, data.length, Endian.little);
    builder.add(dataLen.buffer.asUint8List());
    builder.add(data);
  }
  return builder.takeBytes();
}
