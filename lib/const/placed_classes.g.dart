// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'placed_classes.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

PlacedWidget _$PlacedWidgetFromJson(Map<String, dynamic> json) => PlacedWidget(
      position: const OffsetConverter()
          .fromJson(json['position'] as Map<String, dynamic>),
      id: json['id'] as String,
      isDeleted: json['isDeleted'] as bool? ?? false,
    )..caption = json['caption'] as String?;

Map<String, dynamic> _$PlacedWidgetToJson(PlacedWidget instance) =>
    <String, dynamic>{
      'id': instance.id,
      'isDeleted': instance.isDeleted,
      if (instance.caption case final value?) 'caption': value,
      'position': const OffsetConverter().toJson(instance.position),
    };

PlacedText _$PlacedTextFromJson(Map<String, dynamic> json) => PlacedText(
      position: const OffsetConverter()
          .fromJson(json['position'] as Map<String, dynamic>),
      id: json['id'] as String,
      size: (json['size'] as num?)?.toDouble() ?? 185.0,
      fontSize: (json['fontSize'] as num?)?.toDouble() ?? 16.0,
      sizeVersion: (json['sizeVersion'] as num?)?.toInt(),
      tagColorValue: (json['tagColorValue'] as num?)?.toInt(),
    )
      ..isDeleted = json['isDeleted'] as bool? ?? false
      ..caption = json['caption'] as String?
      ..text = json['text'] as String;

Map<String, dynamic> _$PlacedTextToJson(PlacedText instance) =>
    <String, dynamic>{
      'id': instance.id,
      'isDeleted': instance.isDeleted,
      if (instance.caption case final value?) 'caption': value,
      'position': const OffsetConverter().toJson(instance.position),
      'text': instance.text,
      'size': instance.size,
      'fontSize': instance.fontSize,
      'sizeVersion': instance.sizeVersion,
      'tagColorValue': instance.tagColorValue,
    };

PlacedImage _$PlacedImageFromJson(Map<String, dynamic> json) => PlacedImage(
      position: const OffsetConverter()
          .fromJson(json['position'] as Map<String, dynamic>),
      id: json['id'] as String,
      aspectRatio: (json['aspectRatio'] as num).toDouble(),
      scale: (json['scale'] as num).toDouble(),
      fileExtension: json['fileExtension'] as String?,
      sizeVersion: (json['sizeVersion'] as num?)?.toInt(),
      tagColorValue: (json['tagColorValue'] as num?)?.toInt(),
      link: json['link'] as String? ?? '',
      assetId: json['assetId'] as String?,
    )
      ..isDeleted = json['isDeleted'] as bool? ?? false
      ..caption = json['caption'] as String?;

Map<String, dynamic> _$PlacedImageToJson(PlacedImage instance) =>
    <String, dynamic>{
      'id': instance.id,
      'isDeleted': instance.isDeleted,
      if (instance.caption case final value?) 'caption': value,
      'position': const OffsetConverter().toJson(instance.position),
      'aspectRatio': instance.aspectRatio,
      if (instance.assetId case final value?) 'assetId': value,
      'fileExtension': instance.fileExtension,
      'scale': instance.scale,
      'sizeVersion': instance.sizeVersion,
      'tagColorValue': instance.tagColorValue,
      'link': instance.link,
    };

PlacedAgent _$PlacedAgentFromJson(Map<String, dynamic> json) => PlacedAgent(
      type: const AgentTypeCompatConverter().fromJson(json['type']),
      position: const OffsetConverter()
          .fromJson(json['position'] as Map<String, dynamic>),
      id: json['id'] as String,
      isAlly: json['isAlly'] as bool? ?? true,
      lineUpID: json['lineUpID'] as String?,
      state: json['state'] == null
          ? AgentState.none
          : const AgentStateCompatConverter().fromJson(json['state']),
      weapon: $enumDecodeNullable(_$WeaponTypeEnumMap, json['weapon']) ??
          WeaponType.none,
    )
      ..isDeleted = json['isDeleted'] as bool? ?? false
      ..caption = json['caption'] as String?;

Map<String, dynamic> _$PlacedAgentToJson(PlacedAgent instance) =>
    <String, dynamic>{
      'id': instance.id,
      'isDeleted': instance.isDeleted,
      if (instance.caption case final value?) 'caption': value,
      'position': const OffsetConverter().toJson(instance.position),
      'type': const AgentTypeCompatConverter().toJson(instance.type),
      'isAlly': instance.isAlly,
      'state': const AgentStateCompatConverter().toJson(instance.state),
      'weapon': _$WeaponTypeEnumMap[instance.weapon]!,
      'lineUpID': instance.lineUpID,
    };

const _$WeaponTypeEnumMap = {
  WeaponType.none: 'none',
  WeaponType.classic: 'classic',
  WeaponType.shorty: 'shorty',
  WeaponType.frenzy: 'frenzy',
  WeaponType.ghost: 'ghost',
  WeaponType.bandit: 'bandit',
  WeaponType.sheriff: 'sheriff',
  WeaponType.bulldog: 'bulldog',
  WeaponType.guardian: 'guardian',
  WeaponType.phantom: 'phantom',
  WeaponType.vandal: 'vandal',
  WeaponType.bucky: 'bucky',
  WeaponType.judge: 'judge',
  WeaponType.stinger: 'stinger',
  WeaponType.spectre: 'spectre',
  WeaponType.marshal: 'marshal',
  WeaponType.outlaw: 'outlaw',
  WeaponType.operator: 'operator',
  WeaponType.ares: 'ares',
  WeaponType.odin: 'odin',
  WeaponType.warden: 'warden',
};

PlacedViewConeAgent _$PlacedViewConeAgentFromJson(Map<String, dynamic> json) =>
    PlacedViewConeAgent(
      type: const AgentTypeCompatConverter().fromJson(json['type']),
      position: const OffsetConverter()
          .fromJson(json['position'] as Map<String, dynamic>),
      id: json['id'] as String,
      presetType:
          const UtilityTypeCompatConverter().fromJson(json['presetType']),
      rotation: (json['rotation'] as num?)?.toDouble() ?? 0,
      length: (json['length'] as num?)?.toDouble() ?? 0,
      visionElevation: (json['visionElevation'] as num?)?.toDouble(),
      isAlly: json['isAlly'] as bool? ?? true,
      state: json['state'] == null
          ? AgentState.none
          : const AgentStateCompatConverter().fromJson(json['state']),
      weapon: $enumDecodeNullable(_$WeaponTypeEnumMap, json['weapon']) ??
          WeaponType.none,
    )
      ..isDeleted = json['isDeleted'] as bool? ?? false
      ..caption = json['caption'] as String?;

Map<String, dynamic> _$PlacedViewConeAgentToJson(
        PlacedViewConeAgent instance) =>
    <String, dynamic>{
      'id': instance.id,
      'isDeleted': instance.isDeleted,
      if (instance.caption case final value?) 'caption': value,
      'position': const OffsetConverter().toJson(instance.position),
      'type': const AgentTypeCompatConverter().toJson(instance.type),
      'isAlly': instance.isAlly,
      'state': const AgentStateCompatConverter().toJson(instance.state),
      'weapon': _$WeaponTypeEnumMap[instance.weapon]!,
      'presetType':
          const UtilityTypeCompatConverter().toJson(instance.presetType),
      'rotation': instance.rotation,
      'length': instance.length,
      'visionElevation': instance.visionElevation,
    };

PlacedCircleAgent _$PlacedCircleAgentFromJson(Map<String, dynamic> json) =>
    PlacedCircleAgent(
      type: const AgentTypeCompatConverter().fromJson(json['type']),
      position: const OffsetConverter()
          .fromJson(json['position'] as Map<String, dynamic>),
      id: json['id'] as String,
      diameterMeters: (json['diameterMeters'] as num?)?.toDouble() ?? 0,
      colorValue: (json['colorValue'] as num?)?.toInt() ?? 0xFFFFFFFF,
      opacityPercent: (json['opacityPercent'] as num?)?.toInt() ?? 100,
      isAlly: json['isAlly'] as bool? ?? true,
      state: json['state'] == null
          ? AgentState.none
          : const AgentStateCompatConverter().fromJson(json['state']),
      weapon: $enumDecodeNullable(_$WeaponTypeEnumMap, json['weapon']) ??
          WeaponType.none,
    )
      ..isDeleted = json['isDeleted'] as bool? ?? false
      ..caption = json['caption'] as String?;

Map<String, dynamic> _$PlacedCircleAgentToJson(PlacedCircleAgent instance) =>
    <String, dynamic>{
      'id': instance.id,
      'isDeleted': instance.isDeleted,
      if (instance.caption case final value?) 'caption': value,
      'position': const OffsetConverter().toJson(instance.position),
      'type': const AgentTypeCompatConverter().toJson(instance.type),
      'isAlly': instance.isAlly,
      'state': const AgentStateCompatConverter().toJson(instance.state),
      'weapon': _$WeaponTypeEnumMap[instance.weapon]!,
      'diameterMeters': instance.diameterMeters,
      'colorValue': instance.colorValue,
      'opacityPercent': instance.opacityPercent,
    };

PlacedAbility _$PlacedAbilityFromJson(Map<String, dynamic> json) =>
    PlacedAbility(
      data: const AbilityInfoConverter()
          .fromJson(json['data'] as Map<String, dynamic>),
      position: const OffsetConverter()
          .fromJson(json['position'] as Map<String, dynamic>),
      id: json['id'] as String,
      isAlly: json['isAlly'] as bool? ?? true,
      length: (json['length'] as num?)?.toDouble() ?? 0,
      lineUpID: json['lineUpID'] as String?,
      rotation: (json['rotation'] as num?)?.toDouble() ?? 0,
      visualState: json['visualState'] == null
          ? const AbilityVisualState()
          : _abilityVisualStateFromJson(
              json['visualState'] as Map<String, dynamic>?),
      armLengthsMeters: (json['armLengthsMeters'] as List<dynamic>?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [10.0, 10.0, 10.0, 10.0],
      wallPath: _$JsonConverterFromJson<List<dynamic>, List<Offset>>(
          json['wallPath'], const OffsetListConverter().fromJson),
      rangeOpacityPercent: (json['rangeOpacityPercent'] as num?)?.toInt(),
    )
      ..isDeleted = json['isDeleted'] as bool? ?? false
      ..caption = json['caption'] as String?;

Map<String, dynamic> _$PlacedAbilityToJson(PlacedAbility instance) =>
    <String, dynamic>{
      'id': instance.id,
      'isDeleted': instance.isDeleted,
      if (instance.caption case final value?) 'caption': value,
      'position': const OffsetConverter().toJson(instance.position),
      'data': const AbilityInfoConverter().toJson(instance.data),
      'isAlly': instance.isAlly,
      'rotation': instance.rotation,
      'length': instance.length,
      'lineUpID': instance.lineUpID,
      'visualState': _abilityVisualStateToJson(instance.visualState),
      'armLengthsMeters': instance.armLengthsMeters,
      if (_$JsonConverterToJson<List<dynamic>, List<Offset>>(
              instance.wallPath, const OffsetListConverter().toJson)
          case final value?)
        'wallPath': value,
      if (instance.rangeOpacityPercent case final value?)
        'rangeOpacityPercent': value,
    };

Value? _$JsonConverterFromJson<Json, Value>(
  Object? json,
  Value? Function(Json json) fromJson,
) =>
    json == null ? null : fromJson(json as Json);

Json? _$JsonConverterToJson<Json, Value>(
  Value? value,
  Json? Function(Value value) toJson,
) =>
    value == null ? null : toJson(value);

AbilityVisualState _$AbilityVisualStateFromJson(Map<String, dynamic> json) =>
    AbilityVisualState(
      showRangeOutline: json['showRangeOutline'] as bool? ?? true,
      showRangeFill: json['showRangeFill'] as bool? ?? true,
      showInnerOutline: json['showInnerOutline'] as bool? ?? true,
      showInnerFill: json['showInnerFill'] as bool? ?? true,
      showVisionCone: json['showVisionCone'] as bool? ?? true,
    );

Map<String, dynamic> _$AbilityVisualStateToJson(AbilityVisualState instance) =>
    <String, dynamic>{
      'showRangeOutline': instance.showRangeOutline,
      'showRangeFill': instance.showRangeFill,
      'showInnerOutline': instance.showInnerOutline,
      'showInnerFill': instance.showInnerFill,
      'showVisionCone': instance.showVisionCone,
    };

PlacedUtility _$PlacedUtilityFromJson(Map<String, dynamic> json) =>
    PlacedUtility(
      type: const UtilityTypeCompatConverter().fromJson(json['type']),
      position: const OffsetConverter()
          .fromJson(json['position'] as Map<String, dynamic>),
      id: json['id'] as String,
      isAlly: json['isAlly'] as bool? ?? true,
      angle: (json['angle'] as num?)?.toDouble() ?? 0.0,
      visionElevation: (json['visionElevation'] as num?)?.toDouble(),
      customDiameter: (json['customDiameter'] as num?)?.toDouble(),
      customWidth: (json['customWidth'] as num?)?.toDouble(),
      customLength: (json['customLength'] as num?)?.toDouble(),
      customColorValue: (json['customColorValue'] as num?)?.toInt(),
      customOpacityPercent: (json['customOpacityPercent'] as num?)?.toInt(),
      mapDoor: json['mapDoor'] as String?,
      isZone: json['isZone'] as bool? ?? false,
    )
      ..isDeleted = json['isDeleted'] as bool? ?? false
      ..caption = json['caption'] as String?
      ..rotation = (json['rotation'] as num).toDouble()
      ..length = (json['length'] as num).toDouble();

Map<String, dynamic> _$PlacedUtilityToJson(PlacedUtility instance) =>
    <String, dynamic>{
      'id': instance.id,
      'isDeleted': instance.isDeleted,
      if (instance.caption case final value?) 'caption': value,
      'position': const OffsetConverter().toJson(instance.position),
      'type': const UtilityTypeCompatConverter().toJson(instance.type),
      'rotation': instance.rotation,
      'length': instance.length,
      'angle': instance.angle,
      'visionElevation': instance.visionElevation,
      'customDiameter': instance.customDiameter,
      'customWidth': instance.customWidth,
      'customLength': instance.customLength,
      'customColorValue': instance.customColorValue,
      'customOpacityPercent': instance.customOpacityPercent,
      'isAlly': instance.isAlly,
      if (instance.mapDoor case final value?) 'mapDoor': value,
      if (PlacedUtility._trueOrNull(instance.isZone) case final value?)
        'isZone': value,
    };
