import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/settings.dart';
import 'package:uuid/uuid.dart';

class MapThemePalette extends HiveObject {
  final int baseColorValue;
  final int detailColorValue;
  final int highlightColorValue;

  MapThemePalette({
    required this.baseColorValue,
    required this.detailColorValue,
    required this.highlightColorValue,
  });

  Color get baseColor => Color(baseColorValue);
  Color get detailColor => Color(detailColorValue);
  Color get highlightColor => Color(highlightColorValue);

  MapThemePalette copyWith({
    int? baseColorValue,
    int? detailColorValue,
    int? highlightColorValue,
  }) {
    return MapThemePalette(
      baseColorValue: baseColorValue ?? this.baseColorValue,
      detailColorValue: detailColorValue ?? this.detailColorValue,
      highlightColorValue: highlightColorValue ?? this.highlightColorValue,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'base': _toHex(baseColorValue),
      'detail': _toHex(detailColorValue),
      'highlight': _toHex(highlightColorValue),
    };
  }

  factory MapThemePalette.fromJson(Map<String, dynamic> json) {
    return MapThemePalette(
      baseColorValue: _fromHex(json['base']?.toString()),
      detailColorValue: _fromHex(json['detail']?.toString()),
      highlightColorValue: _fromHex(json['highlight']?.toString()),
    );
  }

  static String _toHex(int colorValue) {
    final rgb = colorValue & 0x00FFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  static int _fromHex(String? hex) {
    if (hex == null || hex.isEmpty) {
      return 0xFF000000;
    }
    final cleaned = hex.startsWith('#') ? hex.substring(1) : hex;
    final normalized = cleaned.length == 6 ? 'FF$cleaned' : cleaned;
    return int.parse(normalized, radix: 16);
  }

  @override
  bool operator ==(Object other) {
    return other is MapThemePalette &&
        other.baseColorValue == baseColorValue &&
        other.detailColorValue == detailColorValue &&
        other.highlightColorValue == highlightColorValue;
  }

  @override
  int get hashCode =>
      Object.hash(baseColorValue, detailColorValue, highlightColorValue);
}

class MapThemeProfile extends HiveObject {
  final String id;
  final String name;
  final MapThemePalette palette;
  final bool isBuiltIn;
  final DateTime createdAt;

  MapThemeProfile({
    required this.id,
    required this.name,
    required this.palette,
    required this.isBuiltIn,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  MapThemeProfile copyWith({
    String? id,
    String? name,
    MapThemePalette? palette,
    bool? isBuiltIn,
    DateTime? createdAt,
  }) {
    return MapThemeProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      palette: palette ?? this.palette,
      isBuiltIn: isBuiltIn ?? this.isBuiltIn,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}

class AppPreferences extends HiveObject {
  final String defaultThemeProfileIdForNewStrategies;
  final bool autosaveEnabled;
  final double defaultAgentSizeForNewStrategies;
  final double defaultAbilitySizeForNewStrategies;
  final bool defaultNeutralTeamColorsForNewStrategies;
  final bool showSpawnBarrier;
  final bool showUltOrbs;
  final bool showRegionNames;
  final bool showCaptions;
  final double pagesBarExpandedHeight;
  final double pagesBarWidth;
  final List<int> customColorValues;
  final Map<String, String> customShortcutBindings;
  final String librarySortByName;
  final String librarySortOrderName;
  final int drawingColorValue;
  final double drawingThickness;
  final bool discordPresenceEnabled;
  final double videoExportStepDurationSeconds;

  /// How strongly the dot grid behind maps and the library draws, from 0
  /// (hidden) to 1 (the original look).
  final double backgroundDotOpacity;

  /// How strongly view cones show on the map, from [minViewConeOpacity] to 1
  /// (the original look).
  final double viewConeOpacity;

  /// Never 0: a cone that can't be seen looks like a cone that's broken.
  static const double minViewConeOpacity = 0.1;

  /// Whether this install has shown the welcome tour, the card that
  /// introduces accounts, the cloud, and replays. Stores written before the
  /// tour existed read false, so updating users see it once.
  final bool welcomeTourSeen;

  /// Whether screenshots leave out the backdrop behind the map (the dark
  /// gradient and the dot grid), so the PNG is transparent around the map.
  final bool transparentScreenshotBackground;

  /// The same choice for video export, asked separately: a transparent video
  /// is a lossless .mov for editing, not an MP4 to share.
  final bool transparentVideoBackground;

  final bool includeScreenshotCaptions;

  final bool includeVideoCaptions;

  /// Whether this install has said that a drag on the map selects and Space
  /// moves the map. Stores written before selection existed read false, so
  /// updating users are told once.
  final bool canvasSelectionHintSeen;

  /// The language the user picked in settings ('en', 'ja', 'zh'), or null to
  /// follow the computer's or browser's language.
  final String? languageCode;

  final List<String> abilityLookHiddenParts;
  final Map<String, String> abilityLookExceptions;

  /// How strongly a newly placed ability draws its ranges, in percent.
  final int abilityLookRangeOpacityPercent;

  AppPreferences({
    required this.defaultThemeProfileIdForNewStrategies,
    this.autosaveEnabled = true,
    this.defaultAgentSizeForNewStrategies = Settings.agentSize,
    this.defaultAbilitySizeForNewStrategies = Settings.abilitySize,
    this.defaultNeutralTeamColorsForNewStrategies = false,
    this.showSpawnBarrier = false,
    this.showUltOrbs = false,
    this.showRegionNames = false,
    this.showCaptions = true,
    this.pagesBarExpandedHeight = 310.0,
    this.pagesBarWidth = 224.0,
    List<int>? customColorValues,
    Map<String, String>? customShortcutBindings,
    this.librarySortByName = 'dateCreated',
    this.librarySortOrderName = 'ascending',
    this.drawingColorValue = 0xFFFFFFFF,
    this.drawingThickness = Settings.defaultStrokeThickness,
    this.discordPresenceEnabled = true,
    this.videoExportStepDurationSeconds = 3.0,
    this.backgroundDotOpacity = 1.0,
    this.viewConeOpacity = 1.0,
    this.welcomeTourSeen = false,
    this.transparentScreenshotBackground = false,
    this.transparentVideoBackground = false,
    this.includeScreenshotCaptions = false,
    this.includeVideoCaptions = false,
    this.canvasSelectionHintSeen = false,
    this.languageCode,
    List<String>? abilityLookHiddenParts,
    Map<String, String>? abilityLookExceptions,
    this.abilityLookRangeOpacityPercent = 100,
  })  : customColorValues = List.unmodifiable(customColorValues ?? const []),
        customShortcutBindings =
            Map.unmodifiable(customShortcutBindings ?? const {}),
        abilityLookHiddenParts =
            List.unmodifiable(abilityLookHiddenParts ?? const []),
        abilityLookExceptions =
            Map.unmodifiable(abilityLookExceptions ?? const {});

  AppPreferences copyWith({
    String? defaultThemeProfileIdForNewStrategies,
    bool? autosaveEnabled,
    double? defaultAgentSizeForNewStrategies,
    double? defaultAbilitySizeForNewStrategies,
    bool? defaultNeutralTeamColorsForNewStrategies,
    bool? showSpawnBarrier,
    bool? showUltOrbs,
    bool? showRegionNames,
    bool? showCaptions,
    double? pagesBarExpandedHeight,
    double? pagesBarWidth,
    List<int>? customColorValues,
    Map<String, String>? customShortcutBindings,
    String? librarySortByName,
    String? librarySortOrderName,
    int? drawingColorValue,
    double? drawingThickness,
    bool? discordPresenceEnabled,
    double? videoExportStepDurationSeconds,
    double? backgroundDotOpacity,
    double? viewConeOpacity,
    bool? welcomeTourSeen,
    bool? transparentScreenshotBackground,
    bool? transparentVideoBackground,
    bool? includeScreenshotCaptions,
    bool? includeVideoCaptions,
    bool? canvasSelectionHintSeen,
    // A function, so that null (follow the system) can be told from unchanged.
    String? Function()? languageCode,
    List<String>? abilityLookHiddenParts,
    Map<String, String>? abilityLookExceptions,
    int? abilityLookRangeOpacityPercent,
  }) {
    return AppPreferences(
      defaultThemeProfileIdForNewStrategies:
          defaultThemeProfileIdForNewStrategies ??
              this.defaultThemeProfileIdForNewStrategies,
      autosaveEnabled: autosaveEnabled ?? this.autosaveEnabled,
      defaultAgentSizeForNewStrategies: defaultAgentSizeForNewStrategies ??
          this.defaultAgentSizeForNewStrategies,
      defaultAbilitySizeForNewStrategies: defaultAbilitySizeForNewStrategies ??
          this.defaultAbilitySizeForNewStrategies,
      defaultNeutralTeamColorsForNewStrategies:
          defaultNeutralTeamColorsForNewStrategies ??
              this.defaultNeutralTeamColorsForNewStrategies,
      showSpawnBarrier: showSpawnBarrier ?? this.showSpawnBarrier,
      showUltOrbs: showUltOrbs ?? this.showUltOrbs,
      showRegionNames: showRegionNames ?? this.showRegionNames,
      showCaptions: showCaptions ?? this.showCaptions,
      pagesBarExpandedHeight:
          pagesBarExpandedHeight ?? this.pagesBarExpandedHeight,
      pagesBarWidth: pagesBarWidth ?? this.pagesBarWidth,
      customColorValues: customColorValues ?? this.customColorValues,
      customShortcutBindings:
          customShortcutBindings ?? this.customShortcutBindings,
      librarySortByName: librarySortByName ?? this.librarySortByName,
      librarySortOrderName: librarySortOrderName ?? this.librarySortOrderName,
      drawingColorValue: drawingColorValue ?? this.drawingColorValue,
      drawingThickness: drawingThickness ?? this.drawingThickness,
      discordPresenceEnabled:
          discordPresenceEnabled ?? this.discordPresenceEnabled,
      videoExportStepDurationSeconds:
          videoExportStepDurationSeconds ?? this.videoExportStepDurationSeconds,
      backgroundDotOpacity: backgroundDotOpacity ?? this.backgroundDotOpacity,
      viewConeOpacity: viewConeOpacity ?? this.viewConeOpacity,
      welcomeTourSeen: welcomeTourSeen ?? this.welcomeTourSeen,
      transparentScreenshotBackground: transparentScreenshotBackground ??
          this.transparentScreenshotBackground,
      transparentVideoBackground:
          transparentVideoBackground ?? this.transparentVideoBackground,
      includeScreenshotCaptions:
          includeScreenshotCaptions ?? this.includeScreenshotCaptions,
      includeVideoCaptions: includeVideoCaptions ?? this.includeVideoCaptions,
      canvasSelectionHintSeen:
          canvasSelectionHintSeen ?? this.canvasSelectionHintSeen,
      languageCode: languageCode == null ? this.languageCode : languageCode(),
      abilityLookHiddenParts:
          abilityLookHiddenParts ?? this.abilityLookHiddenParts,
      abilityLookExceptions:
          abilityLookExceptions ?? this.abilityLookExceptions,
      abilityLookRangeOpacityPercent:
          abilityLookRangeOpacityPercent ?? this.abilityLookRangeOpacityPercent,
    );
  }
}

class StrategyThemeState {
  final String? profileId;
  final MapThemePalette? overridePalette;

  const StrategyThemeState({
    this.profileId,
    this.overridePalette,
  });

  StrategyThemeState copyWith({
    String? profileId,
    bool clearProfileId = false,
    MapThemePalette? overridePalette,
    bool clearOverride = false,
  }) {
    return StrategyThemeState(
      profileId: clearProfileId ? null : (profileId ?? this.profileId),
      overridePalette:
          clearOverride ? null : (overridePalette ?? this.overridePalette),
    );
  }
}

class MapThemeProfilesState {
  final List<MapThemeProfile> profiles;
  final String defaultProfileIdForNewStrategies;

  const MapThemeProfilesState({
    required this.profiles,
    required this.defaultProfileIdForNewStrategies,
  });

  MapThemeProfilesState copyWith({
    List<MapThemeProfile>? profiles,
    String? defaultProfileIdForNewStrategies,
  }) {
    return MapThemeProfilesState(
      profiles: profiles ?? this.profiles,
      defaultProfileIdForNewStrategies: defaultProfileIdForNewStrategies ??
          this.defaultProfileIdForNewStrategies,
    );
  }
}

final mapThemeProfilesProvider =
    NotifierProvider<MapThemeProfilesProvider, MapThemeProfilesState>(
        MapThemeProfilesProvider.new);

final appPreferencesProvider =
    NotifierProvider<AppPreferencesNotifier, AppPreferences>(
        AppPreferencesNotifier.new);

final strategyThemeProvider =
    NotifierProvider<StrategyThemeProvider, StrategyThemeState>(
        StrategyThemeProvider.new);

final effectiveMapThemePaletteProvider = Provider<MapThemePalette>((ref) {
  final profilesState = ref.watch(mapThemeProfilesProvider);
  final strategyTheme = ref.watch(strategyThemeProvider);

  if (strategyTheme.overridePalette != null) {
    return strategyTheme.overridePalette!;
  }

  final profileId = strategyTheme.profileId ??
      MapThemeProfilesProvider.immutableDefaultProfileId;
  final selected = profilesState.profiles.firstWhere(
    (profile) => profile.id == profileId,
    orElse: () => profilesState.profiles.firstWhere(
      (profile) =>
          profile.id == MapThemeProfilesProvider.immutableDefaultProfileId,
      orElse: () => MapThemeProfilesProvider.immutableDefaultProfile,
    ),
  );
  return selected.palette;
});

class MapThemeProfilesProvider extends Notifier<MapThemeProfilesState> {
  static const String immutableDefaultProfileId = 'immutable-default-map-theme';
  static const String immutableValorantProfileId =
      'immutable-valorant-map-theme';
  static const String immutableLotusMossProfileId =
      'immutable-lotus-moss-map-theme';
  static const String appPreferencesSingletonKey = 'app_preferences';
  static const int customProfilesSoftCap = 10;

  /// The walls are the map art's own wall colour (`MapSvgSourceColors.detail`)
  /// about a third darker, so the map sits behind what is placed on it. The
  /// floor and sites are the art's own. A store that holds an earlier Default
  /// takes this one at launch ([bootstrap]).
  static final MapThemePalette immutableDefaultPalette = MapThemePalette(
    baseColorValue: 0xFF271406,
    detailColorValue: 0xFF784700,
    highlightColorValue: 0xFFF08234,
  );

  static final MapThemeProfile immutableDefaultProfile = MapThemeProfile(
    id: immutableDefaultProfileId,
    name: 'Default',
    palette: immutableDefaultPalette,
    isBuiltIn: true,
  );

  static final MapThemePalette immutableValorantPalette = MapThemePalette(
    baseColorValue: 0xFF767676,
    detailColorValue: 0xFFFFFFFF,
    highlightColorValue: 0xFFF6F23E,
  );

  static final MapThemeProfile immutableValorantProfile = MapThemeProfile(
    id: immutableValorantProfileId,
    name: 'Valorant',
    palette: immutableValorantPalette,
    isBuiltIn: true,
  );

  static final MapThemePalette immutableLotusMossPalette = MapThemePalette(
    baseColorValue: 0xFF18221A,
    detailColorValue: 0xFF7FA36B,
    highlightColorValue: 0xFFE3C567,
  );

  static final MapThemeProfile immutableLotusMossProfile = MapThemeProfile(
    id: immutableLotusMossProfileId,
    name: 'Lotus Moss',
    palette: immutableLotusMossPalette,
    isBuiltIn: true,
  );

  /// Every store gets each of these on launch ([bootstrap] writes any that
  /// are missing), so adding one here ships it to existing users too.
  static final List<MapThemeProfile> immutableBuiltInProfiles = [
    immutableDefaultProfile,
    immutableValorantProfile,
    immutableLotusMossProfile,
  ];

  @override
  MapThemeProfilesState build() {
    final profileBox =
        Hive.box<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
    final appPrefsBox =
        Hive.box<AppPreferences>(HiveBoxNames.appPreferencesBox);

    final allProfiles = profileBox.values.toList(growable: false);
    final profilesById = {
      for (final profile in allProfiles) profile.id: profile,
    };
    final builtInProfiles = immutableBuiltInProfiles
        .map((builtIn) => profilesById[builtIn.id] ?? builtIn)
        .toList(growable: false);
    final builtInProfileIds =
        builtInProfiles.map((profile) => profile.id).toSet();
    // Oldest first, so a new or imported profile lands at the end of the
    // list. Box order follows the random profile ids.
    final customProfiles = allProfiles
        .where((profile) => !builtInProfileIds.contains(profile.id))
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final sortedProfiles = [
      ...builtInProfiles,
      ...customProfiles,
    ];

    final appPrefs = appPrefsBox.get(appPreferencesSingletonKey);
    final defaultProfileId = appPrefs?.defaultThemeProfileIdForNewStrategies ??
        immutableDefaultProfileId;

    final resolvedDefault =
        sortedProfiles.any((profile) => profile.id == defaultProfileId)
            ? defaultProfileId
            : immutableDefaultProfileId;

    return MapThemeProfilesState(
      profiles: sortedProfiles,
      defaultProfileIdForNewStrategies: resolvedDefault,
    );
  }

  bool get customProfilesAtCap =>
      state.profiles.where((profile) => !profile.isBuiltIn).length >=
      customProfilesSoftCap;

  Future<void> refreshFromHive() async {
    state = build();
  }

  Future<MapThemeProfile?> createProfile({
    required String name,
    required MapThemePalette palette,
  }) async {
    if (customProfilesAtCap) {
      return null;
    }
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      return null;
    }
    final profile = MapThemeProfile(
      id: const Uuid().v4(),
      name: trimmedName,
      palette: palette,
      isBuiltIn: false,
    );
    await Hive.box<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox)
        .put(profile.id, profile);
    await refreshFromHive();
    return profile;
  }

  /// Returns false when nothing was written (unknown or built-in profile,
  /// or an empty name) so callers never report a success that didn't happen.
  Future<bool> renameProfile({
    required String profileId,
    required String newName,
  }) async {
    final profile = _findProfile(profileId);
    if (profile == null || profile.isBuiltIn) {
      return false;
    }
    final trimmed = newName.trim();
    if (trimmed.isEmpty) {
      return false;
    }
    final updated = profile.copyWith(name: trimmed);
    await Hive.box<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox)
        .put(updated.id, updated);
    await refreshFromHive();
    return true;
  }

  /// Returns false when nothing was written (unknown or built-in profile).
  Future<bool> updateProfilePalette({
    required String profileId,
    required MapThemePalette palette,
  }) async {
    final profile = _findProfile(profileId);
    if (profile == null || profile.isBuiltIn) {
      return false;
    }
    final updated = profile.copyWith(palette: palette);
    await Hive.box<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox)
        .put(updated.id, updated);
    await refreshFromHive();
    return true;
  }

  Future<void> deleteProfile(String profileId) async {
    final profile = _findProfile(profileId);
    if (profile == null || profile.isBuiltIn) {
      return;
    }
    await Hive.box<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox)
        .delete(profileId);

    if (state.defaultProfileIdForNewStrategies == profileId) {
      await setDefaultProfileForNewStrategies(immutableDefaultProfileId);
    } else {
      await refreshFromHive();
    }
  }

  Future<void> setDefaultProfileForNewStrategies(String profileId) async {
    final profileExists = state.profiles.any((p) => p.id == profileId);
    final resolvedProfileId =
        profileExists ? profileId : immutableDefaultProfileId;
    // Through the preferences notifier, which writes the whole record: a
    // write of its own made after this one would otherwise put back the
    // default it read at startup.
    await ref
        .read(appPreferencesProvider.notifier)
        .setDefaultThemeProfileIdForNewStrategies(resolvedProfileId);
    await refreshFromHive();
  }

  MapThemeProfile? _findProfile(String profileId) {
    return state.profiles
            .firstWhere(
              (profile) => profile.id == profileId,
              orElse: () => MapThemeProfile(
                id: '',
                name: '',
                palette: immutableDefaultPalette,
                isBuiltIn: true,
              ),
            )
            .id
            .isEmpty
        ? null
        : state.profiles.firstWhere((profile) => profile.id == profileId);
  }

  static Future<void> bootstrap() async {
    final profileBox =
        Hive.box<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
    final appPrefsBox =
        Hive.box<AppPreferences>(HiveBoxNames.appPreferencesBox);

    for (final builtIn in immutableBuiltInProfiles) {
      final existing = profileBox.get(builtIn.id);
      if (existing == null) {
        await profileBox.put(
          builtIn.id,
          builtIn.copyWith(
            createdAt: DateTime.now(),
          ),
        );
        continue;
      }
      if (_shouldRepairBuiltIn(existing: existing, expected: builtIn)) {
        await profileBox.put(
          builtIn.id,
          builtIn.copyWith(
            createdAt: DateTime.now(),
          ),
        );
      }
    }

    final prefs = appPrefsBox.get(appPreferencesSingletonKey);
    if (prefs == null ||
        profileBox.get(prefs.defaultThemeProfileIdForNewStrategies) == null) {
      await appPrefsBox.put(
        appPreferencesSingletonKey,
        (prefs ??
                AppPreferences(
                  defaultThemeProfileIdForNewStrategies:
                      immutableDefaultProfileId,
                ))
            .copyWith(
          defaultThemeProfileIdForNewStrategies: immutableDefaultProfileId,
        ),
      );
    }
  }

  static int nextGeneratedProfileNumber(List<MapThemeProfile> profiles) {
    var highest = 0;
    final pattern = RegExp(r'^Profile (\d+)$');
    for (final profile in profiles) {
      final match = pattern.firstMatch(profile.name);
      if (match == null) {
        continue;
      }
      final value = int.tryParse(match.group(1) ?? '');
      if (value != null) {
        highest = max(highest, value);
      }
    }
    return highest + 1;
  }

  static bool _shouldRepairBuiltIn({
    required MapThemeProfile existing,
    required MapThemeProfile expected,
  }) {
    return !existing.isBuiltIn ||
        existing.name != expected.name ||
        existing.palette != expected.palette;
  }
}

class AppPreferencesNotifier extends Notifier<AppPreferences> {
  Future<void> _writeQueue = Future<void>.value();

  @override
  AppPreferences build() {
    return _readFromHive();
  }

  Future<void> setDefaultThemeProfileIdForNewStrategies(String profileId) {
    return _updatePreferences(
      (current) =>
          current.copyWith(defaultThemeProfileIdForNewStrategies: profileId),
    );
  }

  Future<void> setAutosaveEnabled(bool enabled) {
    return _updatePreferences(
      (current) => current.copyWith(autosaveEnabled: enabled),
    );
  }

  /// [code] is a supported language, or null to follow the system.
  Future<void> setLanguageCode(String? code) {
    return _updatePreferences(
      (current) => current.copyWith(languageCode: () => code),
    );
  }

  Future<void> setDiscordPresenceEnabled(bool enabled) {
    return _updatePreferences(
      (current) => current.copyWith(discordPresenceEnabled: enabled),
    );
  }

  Future<void> setShowSpawnBarrier(bool visible) {
    return _updatePreferences(
      (current) => current.copyWith(showSpawnBarrier: visible),
    );
  }

  Future<void> setShowUltOrbs(bool visible) {
    return _updatePreferences(
      (current) => current.copyWith(showUltOrbs: visible),
    );
  }

  Future<void> setShowCaptions(bool visible) {
    return _updatePreferences(
      (current) => current.copyWith(showCaptions: visible),
    );
  }

  Future<void> setShowRegionNames(bool visible) {
    return _updatePreferences(
      (current) => current.copyWith(showRegionNames: visible),
    );
  }

  Future<void> setDefaultNeutralTeamColorsForNewStrategies(bool enabled) {
    return _updatePreferences(
      (current) => current.copyWith(
        defaultNeutralTeamColorsForNewStrategies: enabled,
      ),
    );
  }

  Future<void> setDefaultAgentSizeForNewStrategies(double size) {
    return _updatePreferences(
      (current) => current.copyWith(
        defaultAgentSizeForNewStrategies: size,
      ),
    );
  }

  Future<void> setDefaultAbilitySizeForNewStrategies(double size) {
    return _updatePreferences(
      (current) => current.copyWith(
        defaultAbilitySizeForNewStrategies: size,
      ),
    );
  }

  Future<void> setPagesBarExpandedHeight(double height) {
    return _updatePreferences(
      (current) => current.copyWith(pagesBarExpandedHeight: height),
    );
  }

  Future<void> setPagesBarWidth(double width) {
    return _updatePreferences(
      (current) => current.copyWith(pagesBarWidth: width),
    );
  }

  Future<void> setCustomColorValues(List<int> colorValues) {
    return _updatePreferences(
      (current) => current.copyWith(
        customColorValues: colorValues.take(15).toList(growable: false),
      ),
    );
  }

  Future<void> setLibrarySort({
    String? sortByName,
    String? sortOrderName,
  }) {
    return _updatePreferences(
      (current) => current.copyWith(
        librarySortByName: sortByName,
        librarySortOrderName: sortOrderName,
      ),
    );
  }

  Future<void> setVideoExportStepDurationSeconds(double seconds) {
    return _updatePreferences(
      (current) => current.copyWith(
        videoExportStepDurationSeconds: seconds.clamp(1.0, 30.0),
      ),
    );
  }

  Future<void> setBackgroundDotOpacity(double opacity) {
    return _updatePreferences(
      (current) => current.copyWith(
        backgroundDotOpacity: opacity.clamp(0.0, 1.0),
      ),
    );
  }

  Future<void> setViewConeOpacity(double opacity) {
    return _updatePreferences(
      (current) => current.copyWith(
        viewConeOpacity: opacity.clamp(
          AppPreferences.minViewConeOpacity,
          1.0,
        ),
      ),
    );
  }

  Future<void> setAbilityLookHiddenParts(Iterable<String> parts) {
    return _updatePreferences(
      (current) => current.copyWith(
        abilityLookHiddenParts: parts.toSet().toList(growable: false),
      ),
    );
  }

  Future<void> setAbilityLookRangeOpacity(int percent) {
    return _updatePreferences(
      (current) => current.copyWith(abilityLookRangeOpacityPercent: percent),
    );
  }

  Future<void> setAbilityLookException(String abilityKey, String? look) {
    return _updatePreferences(
      (current) => current.copyWith(
        abilityLookExceptions: look == null
            ? ({...current.abilityLookExceptions}..remove(abilityKey))
            : {...current.abilityLookExceptions, abilityKey: look},
      ),
    );
  }

  Future<void> setTransparentScreenshotBackground(bool transparent) {
    return _updatePreferences(
      (current) => current.copyWith(
        transparentScreenshotBackground: transparent,
      ),
    );
  }

  Future<void> setIncludeScreenshotCaptions(bool include) {
    return _updatePreferences(
      (current) => current.copyWith(includeScreenshotCaptions: include),
    );
  }

  Future<void> setIncludeVideoCaptions(bool include) {
    return _updatePreferences(
      (current) => current.copyWith(includeVideoCaptions: include),
    );
  }

  Future<void> setTransparentVideoBackground(bool transparent) {
    return _updatePreferences(
      (current) => current.copyWith(transparentVideoBackground: transparent),
    );
  }

  Future<void> markWelcomeTourSeen() {
    return _updatePreferences(
      (current) => current.copyWith(welcomeTourSeen: true),
    );
  }

  Future<void> markCanvasSelectionHintSeen() {
    return _updatePreferences(
      (current) => current.copyWith(canvasSelectionHintSeen: true),
    );
  }

  Future<void> setDrawingDefaults({
    int? colorValue,
    double? thickness,
  }) {
    return _updatePreferences(
      (current) => current.copyWith(
        drawingColorValue: colorValue,
        drawingThickness: thickness,
      ),
    );
  }

  Future<void> setCustomShortcutBinding(
    String shortcutId,
    String serializedBinding,
  ) {
    return _updatePreferences(
      (current) => current.copyWith(
        customShortcutBindings: {
          ...current.customShortcutBindings,
          shortcutId: serializedBinding,
        },
      ),
    );
  }

  Future<void> resetCustomShortcutBinding(String shortcutId) {
    return _updatePreferences(
      (current) => current.copyWith(
        customShortcutBindings: {...current.customShortcutBindings}
          ..remove(shortcutId),
      ),
    );
  }

  Future<void> resetAllCustomShortcutBindings() {
    return _updatePreferences(
      (current) => current.copyWith(customShortcutBindings: const {}),
    );
  }

  Future<void> restoreFromBackup(
    AppPreferences Function(AppPreferences current) restore,
  ) {
    return _updatePreferences(restore);
  }

  Future<void> flushPendingWrites() => _writeQueue;

  Future<void> _updatePreferences(
    AppPreferences Function(AppPreferences current) update,
  ) {
    final updated = update(state);
    state = updated;

    final write = _writeQueue.then<void>(
      (_) => Hive.box<AppPreferences>(HiveBoxNames.appPreferencesBox).put(
        MapThemeProfilesProvider.appPreferencesSingletonKey,
        updated,
      ),
    );
    // Keep later writes moving if this caller observes and handles a failure.
    _writeQueue = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return write;
  }

  AppPreferences _readFromHive() {
    if (!Hive.isBoxOpen(HiveBoxNames.appPreferencesBox)) {
      return AppPreferences(
        defaultThemeProfileIdForNewStrategies:
            MapThemeProfilesProvider.immutableDefaultProfileId,
      );
    }
    return Hive.box<AppPreferences>(HiveBoxNames.appPreferencesBox).get(
          MapThemeProfilesProvider.appPreferencesSingletonKey,
        ) ??
        AppPreferences(
          defaultThemeProfileIdForNewStrategies:
              MapThemeProfilesProvider.immutableDefaultProfileId,
        );
  }
}

class StrategyThemeProvider extends Notifier<StrategyThemeState> {
  @override
  StrategyThemeState build() {
    return const StrategyThemeState();
  }

  void fromStrategy({
    String? profileId,
    MapThemePalette? overridePalette,
  }) {
    if (state.profileId == profileId &&
        state.overridePalette == overridePalette) {
      return;
    }
    state = StrategyThemeState(
      profileId: profileId,
      overridePalette: overridePalette,
    );
  }

  void setProfile(String profileId) {
    state = state.copyWith(
      profileId: profileId,
      clearOverride: true,
    );
  }

  void setOverride(MapThemePalette palette) {
    state = state.copyWith(
      overridePalette: palette,
      clearProfileId: true,
    );
  }

  void clearOverride() {
    state = state.copyWith(clearOverride: true);
  }
}
