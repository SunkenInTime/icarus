import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:icarus/const/settings.dart';
import 'package:json_annotation/json_annotation.dart';
part "strategy_settings_provider.g.dart";

@JsonSerializable()
class StrategySettings extends HiveObject {
  final double agentSize;
  final double abilitySize;
  final bool useNeutralTeamColors;

  StrategySettings({
    this.agentSize = Settings.agentSize,
    this.abilitySize = Settings.abilitySize,
    this.useNeutralTeamColors = false,
  });

  StrategySettings copyWith({
    double? agentSize,
    double? abilitySize,
    bool? useNeutralTeamColors,
    bool? isOpen,
  }) {
    return StrategySettings(
      agentSize: agentSize ?? this.agentSize,
      abilitySize: abilitySize ?? this.abilitySize,
      useNeutralTeamColors: useNeutralTeamColors ?? this.useNeutralTeamColors,
    );
  }

  bool sameAs(StrategySettings other) =>
      agentSize == other.agentSize &&
      abilitySize == other.abilitySize &&
      useNeutralTeamColors == other.useNeutralTeamColors;

  factory StrategySettings.fromJson(Map<String, dynamic> json) =>
      _$StrategySettingsFromJson(json);
  Map<String, dynamic> toJson() => _$StrategySettingsToJson(this);
}

final strategySettingsProvider =
    NotifierProvider<StrategySettingsProvider, StrategySettings>(
        StrategySettingsProvider.new);

class StrategySettingsProvider extends Notifier<StrategySettings> {
  @override
  StrategySettings build() {
    return StrategySettings();
  }

  void fromHive(StrategySettings settings) {
    if (state.sameAs(settings)) return;
    state = settings;
  }

  void openSettings() {
    state = state.copyWith(isOpen: true);
  }

  void closeSettings() {
    state = state.copyWith(isOpen: false);
  }

  StrategySettings fromJson(String jsonString) {
    final settings = StrategySettings.fromJson(jsonDecode(jsonString));
    return settings;
  }

  String toJson() {
    final jsonString = jsonEncode(state.toJson());
    return jsonString;
  }

  static String objectToJson(StrategySettings settings) {
    final jsonString = jsonEncode(settings.toJson());
    return jsonString;
  }

  void updateAgentSize(double size) {
    if (!ref.canEditPages) return;
    state = state.copyWith(agentSize: size);
  }

  void updateAbilitySize(double size) {
    if (!ref.canEditPages) return;
    state = state.copyWith(abilitySize: size);
  }

  void updateNeutralTeamColors(bool value) {
    if (!ref.canEditPages) return;
    state = state.copyWith(useNeutralTeamColors: value);
  }
}
