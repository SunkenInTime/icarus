import 'package:flutter/material.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/widgets/better_color_picker.dart';

const _theme = Settings.tacticalVioletTheme;

final icarusColorPickerStyle = BetterColorPickerStyle(
  darkPalette: BetterColorPickerPalette(
    surface: _theme.card,
    foreground: _theme.foreground,
    mutedForeground: _theme.mutedForeground,
    inputBorder: _theme.border,
    fieldFill: _theme.muted,
  ),
  lightPalette: BetterColorPickerPalette(
    surface: _theme.card,
    foreground: _theme.foreground,
    mutedForeground: _theme.mutedForeground,
    inputBorder: _theme.border,
    fieldFill: _theme.muted,
  ),
  textStyle: TextStyle(
    color: _theme.foreground,
    fontSize: 13,
  ),
  monospaceTextStyle: TextStyle(
    color: _theme.foreground,
    fontSize: 13,
    fontFeatures: const [FontFeature.tabularFigures()],
  ),
  mainSliderRadius: 6,
  channelSliderRadius: 4,
  fieldRadius: 6,
  swatchRadius: 6,
  dialogWidth: 320,
);
