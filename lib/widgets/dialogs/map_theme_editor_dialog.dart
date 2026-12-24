import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/strategy_capabilities.dart';
import 'package:icarus/widgets/edit_refused_words.dart';
import 'package:icarus/widgets/asset_svg.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/widgets/better_color_picker.dart';
import 'package:icarus/widgets/custom_text_field.dart';
import 'package:icarus/widgets/dot_painter.dart';
import 'package:icarus/widgets/canonical_map_artwork.dart';
import 'package:icarus/widgets/icarus_color_picker_style.dart';
import 'package:icarus/widgets/map_svg_color_mapper.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

enum MapThemeEditorMode {
  createProfile,

  /// Change an existing profile everywhere it is used.
  editProfile,

  /// One-off palette for the open strategy only.
  customizeStrategy,
}

Future<void> showMapThemeEditorDialog(
  BuildContext context, {
  required MapThemeEditorMode mode,
  required MapThemePalette initialPalette,
  MapThemeProfile? profile,
}) {
  return showShadDialog<void>(
    context: context,
    builder: (context) => MapThemeEditorDialog(
      mode: mode,
      initialPalette: initialPalette,
      profile: profile,
    ),
  );
}

class MapThemeEditorDialog extends ConsumerStatefulWidget {
  const MapThemeEditorDialog({
    super.key,
    required this.mode,
    required this.initialPalette,
    this.profile,
  }) : assert(
          mode != MapThemeEditorMode.editProfile || profile != null,
          'editProfile requires the profile being edited',
        );

  final MapThemeEditorMode mode;
  final MapThemePalette initialPalette;
  final MapThemeProfile? profile;

  @override
  ConsumerState<MapThemeEditorDialog> createState() =>
      _MapThemeEditorDialogState();
}

enum _PaletteSlot { base, detail, highlight }

const _previewInterval = Duration(milliseconds: 65);

class _MapThemeEditorDialogState extends ConsumerState<MapThemeEditorDialog> {
  late MapThemePalette _palette = widget.initialPalette;
  late MapThemePalette _previewPalette = widget.initialPalette;
  final Map<Object, Future<void>> _previewLoads = {};
  Object? _keptPreview;
  Timer? _previewThrottle;
  late final TextEditingController _nameController = TextEditingController();
  _PaletteSlot _selectedSlot = _PaletteSlot.base;

  @override
  void initState() {
    super.initState();
    switch (widget.mode) {
      case MapThemeEditorMode.createProfile:
        final profiles = ref.read(mapThemeProfilesProvider).profiles;
        _nameController.text =
            "Profile ${MapThemeProfilesProvider.nextGeneratedProfileNumber(
          profiles.where((p) => !p.isBuiltIn).toList(),
        )}";
      case MapThemeEditorMode.editProfile:
        _nameController.text = widget.profile!.name;
      case MapThemeEditorMode.customizeStrategy:
        break;
    }
  }

  @override
  void dispose() {
    _previewThrottle?.cancel();
    _forgetPreviewsExcept(_keptPreview);
    _nameController.dispose();
    super.dispose();
  }

  String _mapAssetOf(MapState mapState) =>
      'assets/maps/${Maps.mapNames[mapState.currentMap]}_map${mapState.isAttack ? "" : "_defense"}.svg';

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final dialogWidth = (screenSize.width - 96).clamp(560.0, 1120.0);
    final dialogHeight = (screenSize.height - 80).clamp(420.0, 780.0);

    final mapAsset = _mapAssetOf(ref.watch(mapProvider));

    return ShadDialog(
      constraints: BoxConstraints(
        maxWidth: dialogWidth,
        maxHeight: dialogHeight,
      ),
      padding: EdgeInsets.zero,
      scrollable: false,
      closeIconPosition: const ShadPosition(top: 14, right: 14),
      child: Material(
        color: Colors.transparent,
        child: SizedBox(
          width: dialogWidth,
          height: dialogHeight,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _buildPreview(mapAsset)),
              Container(
                width: 1,
                color:
                    Settings.tacticalVioletTheme.border.withValues(alpha: 0.9),
              ),
              SizedBox(width: 340, child: _buildControls(context)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPreview(String mapAsset) {
    return Container(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: Alignment.center,
          radius: 1.5,
          colors: [
            Settings.tacticalVioletTheme.card,
            Settings.tacticalVioletTheme.background,
          ],
        ),
      ),
      child: Stack(
        children: [
          const Positioned.fill(
            child: Padding(
              padding: EdgeInsets.all(4),
              child: DotGrid(),
            ),
          ),
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: CanonicalMapArtwork(
                map: ref.watch(mapProvider).currentMap,
                isAttack: ref.watch(mapProvider).isAttack,
                child: AssetSvg(
                  mapAsset,
                  colorMapper: MapSvgColorMapper.forPalette(_previewPalette),
                  fit: BoxFit.contain,
                  semanticsLabel: context.l10n.mapThemeEditorPreviewLabel,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildControls(BuildContext context) {
    final l10n = context.l10n;
    final title = switch (widget.mode) {
      MapThemeEditorMode.createProfile => l10n.mapThemeEditorNewProfileTitle,
      MapThemeEditorMode.editProfile => l10n.mapThemeEditorEditProfileTitle,
      MapThemeEditorMode.customizeStrategy => l10n.mapThemeEditorCustomizeTitle,
    };
    final showNameField = widget.mode != MapThemeEditorMode.customizeStrategy;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 28),
            child: Text(
              title,
              style: ShadTheme.of(context).textTheme.p.copyWith(
                    color: Settings.tacticalVioletTheme.foreground,
                    fontSize: 17,
                    fontWeight: FontWeight.w500,
                  ),
            ),
          ),
          if (widget.mode == MapThemeEditorMode.customizeStrategy) ...[
            const SizedBox(height: 4),
            Text(
              l10n.mapThemeEditorCustomizeDescription,
              style: ShadTheme.of(context).textTheme.small.copyWith(
                    color: Settings.tacticalVioletTheme.mutedForeground,
                  ),
            ),
          ],
          const SizedBox(height: 14),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showNameField) ...[
                    CustomTextField(
                      controller: _nameController,
                      hintText: l10n.mapThemeEditorProfileNameHint,
                    ),
                    const SizedBox(height: 14),
                  ],
                  _buildSlotTabs(context),
                  const SizedBox(height: 12),
                  BetterColorPicker(
                    key: ValueKey(_selectedSlot),
                    value: _selectedSlotColor,
                    initialMode: BetterColorPickerMode.hsv,
                    style: icarusColorPickerStyle,
                    onChanging: (next) => _dragSlot(_selectedSlot, next),
                    onChanged: (next) => _commitSlot(_selectedSlot, next),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          _buildFooter(context),
        ],
      ),
    );
  }

  Widget _buildSlotTabs(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;
    final l10n = context.l10n;

    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: theme.secondary.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildSlotTab(context, _PaletteSlot.base, l10n.mapThemeEditorBase),
            const SizedBox(width: 2),
            _buildSlotTab(
                context, _PaletteSlot.detail, l10n.mapThemeEditorDetail),
            const SizedBox(width: 2),
            _buildSlotTab(
                context, _PaletteSlot.highlight, l10n.mapThemeEditorHighlight),
          ],
        ),
      ),
    );
  }

  Widget _buildSlotTab(BuildContext context, _PaletteSlot slot, String label) {
    final isSelected = _selectedSlot == slot;
    const theme = Settings.tacticalVioletTheme;

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: () => setState(() => _selectedSlot = slot),
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(6),
        hoverColor: theme.secondary.withValues(alpha: 0.45),
        splashFactory: NoSplash.splashFactory,
        child: Ink(
          decoration: BoxDecoration(
            color: isSelected
                ? theme.secondary.withValues(alpha: 0.95)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: _slotColor(slot),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: theme.border),
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  label,
                  style: ShadTheme.of(context).textTheme.small.copyWith(
                        color: isSelected
                            ? theme.foreground
                            : theme.mutedForeground,
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Color get _selectedSlotColor => _slotColor(_selectedSlot);

  Color _slotColor(_PaletteSlot slot) {
    return switch (slot) {
      _PaletteSlot.base => _palette.baseColor,
      _PaletteSlot.detail => _palette.detailColor,
      _PaletteSlot.highlight => _palette.highlightColor,
    };
  }

  MapThemePalette _withSlot(_PaletteSlot slot, Color color) {
    return switch (slot) {
      _PaletteSlot.base => _palette.copyWith(baseColorValue: color.toARGB32()),
      _PaletteSlot.detail =>
        _palette.copyWith(detailColorValue: color.toARGB32()),
      _PaletteSlot.highlight =>
        _palette.copyWith(highlightColorValue: color.toARGB32()),
    };
  }

  void _dragSlot(_PaletteSlot slot, Color color) {
    setState(() => _palette = _withSlot(slot, color));
    if (_previewThrottle == null) _showLatestPreview();
  }

  void _commitSlot(_PaletteSlot slot, Color color) {
    _previewThrottle?.cancel();
    _previewThrottle = null;
    setState(() => _palette = _withSlot(slot, color));
    _showPreview(_palette);
  }

  void _showLatestPreview() {
    _previewThrottle = null;
    if (!mounted || _previewPalette == _palette) return;
    _showPreview(_palette);
    _previewThrottle = Timer(_previewInterval, _showLatestPreview);
  }

  void _showPreview(MapThemePalette palette) {
    if (palette == _previewPalette) return;
    final mapAsset = _mapAssetOf(ref.read(mapProvider));
    final mapper = MapSvgColorMapper.forPalette(palette);
    final key = AssetSvg.cacheKeyOf(context, mapAsset, colorMapper: mapper);
    if (palette != widget.initialPalette) {
      _previewLoads[key] ??=
          AssetSvg.decode(context, mapAsset, colorMapper: mapper);
    }
    _forgetPreviewsExcept(key);
    setState(() => _previewPalette = palette);
  }

  void _forgetPreviewsExcept(Object? kept) {
    for (final key in _previewLoads.keys.toList()) {
      if (key == kept) continue;
      void forgetUnlessBack(Object? _) {
        if (_previewLoads.containsKey(key) || key == _keptPreview) return;
        AssetSvg.forget(key);
      }

      _previewLoads
          .remove(key)!
          .then(forgetUnlessBack, onError: forgetUnlessBack);
    }
  }

  void _keepPreview() {
    final mapAsset = _mapAssetOf(ref.read(mapProvider));
    _keptPreview = AssetSvg.cacheKeyOf(
      context,
      mapAsset,
      colorMapper: MapSvgColorMapper.forPalette(_palette),
    );
  }

  Widget _buildFooter(BuildContext context) {
    final l10n = context.l10n;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          ShadButton.ghost(
            size: ShadButtonSize.sm,
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.commonCancel),
          ),
          const SizedBox(width: 6),
          switch (widget.mode) {
            MapThemeEditorMode.createProfile => ShadButton(
                size: ShadButtonSize.sm,
                onPressed: _saveNewProfile,
                child: Text(l10n.mapThemeEditorSaveProfile),
              ),
            MapThemeEditorMode.editProfile => ShadButton(
                size: ShadButtonSize.sm,
                onPressed: _saveProfileEdits,
                child: Text(l10n.mapThemeEditorSaveChanges),
              ),
            MapThemeEditorMode.customizeStrategy => ShadButton(
                size: ShadButtonSize.sm,
                onPressed: _applyToStrategy,
                child: Text(l10n.commonApply),
              ),
          },
        ],
      ),
    );
  }

  Future<void> _saveNewProfile() async {
    final l10n = context.l10n;
    final created = await ref
        .read(mapThemeProfilesProvider.notifier)
        .createProfile(name: _nameController.text.trim(), palette: _palette);
    if (created == null) {
      Settings.showToast(
        message: l10n.mapThemeEditorCreateFailed,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
      return;
    }
    if (!mounted) return;
    _keepPreview();
    final hasActiveStrategy = ref.read(strategyProvider).stratName != null;
    final gate = hasActiveStrategy
        ? ref
            .read(strategyProvider.notifier)
            .setThemeProfileForCurrentStrategy(created.id)
        : null;
    Navigator.of(context).pop();
    Settings.showToast(
      message: switch (gate) {
        null => l10n.mapThemeEditorSaved,
        EditAllowed() => l10n.mapThemeEditorSavedAndApplied,
        EditRefused() => l10n.mapThemeEditorSavedNotApplied,
      },
      backgroundColor: gate is EditRefused
          ? Settings.tacticalVioletTheme.destructive
          : Settings.tacticalVioletTheme.primary,
    );
  }

  Future<void> _saveProfileEdits() async {
    final profile = widget.profile!;
    final trimmedName = _nameController.text.trim();
    final l10n = context.l10n;
    if (trimmedName.isEmpty) {
      Settings.showToast(
        message: l10n.mapThemeEditorEnterName,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
      return;
    }
    final notifier = ref.read(mapThemeProfilesProvider.notifier);
    final paletteSaved = await notifier.updateProfilePalette(
      profileId: profile.id,
      palette: _palette,
    );
    if (!paletteSaved) {
      Settings.showToast(
        message: l10n.mapThemeEditorUpdateFailed,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
      return;
    }
    var renamed = true;
    if (trimmedName != profile.name) {
      renamed = await notifier.renameProfile(
        profileId: profile.id,
        newName: trimmedName,
      );
    }
    if (!mounted) return;
    _keepPreview();
    Navigator.of(context).pop();
    Settings.showToast(
      message: renamed
          ? l10n.mapThemeEditorUpdated
          : l10n.mapThemeEditorRenameFailed,
      backgroundColor: renamed
          ? Settings.tacticalVioletTheme.primary
          : Settings.tacticalVioletTheme.destructive,
    );
  }

  void _applyToStrategy() {
    final gate = ref
        .read(strategyProvider.notifier)
        .setThemeOverrideForCurrentStrategy(_palette);
    _keepPreview();
    Navigator.of(context).pop();
    tellEditRefused(ref.read(l10nProvider), gate);
  }
}
