import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/widgets/edit_refused_words.dart';
import 'package:icarus/widgets/asset_svg.dart';
import 'package:icarus/const/app_navigator.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/services/map_theme_profile_code.dart';
import 'package:icarus/widgets/canonical_map_artwork.dart';
import 'package:icarus/widgets/context_menu_region.dart';
import 'package:icarus/widgets/custom_text_field.dart';
import 'package:icarus/widgets/dialogs/confirm_alert_dialog.dart';
import 'package:icarus/widgets/dialogs/map_theme_editor_dialog.dart';
import 'package:icarus/widgets/dot_painter.dart';
import 'package:icarus/widgets/map_svg_color_mapper.dart';
import 'package:icarus/widgets/map_theme_tile.dart';
import 'package:icarus/widgets/settings_scope_card.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// The single home for map themes: each is a picture of the map in its colors.
/// With a strategy open a click gives that strategy the theme; from the library
/// it picks the one new strategies start with. Every edit routes through
/// [showMapThemeEditorDialog].
class MapThemeSettingsSection extends ConsumerWidget {
  const MapThemeSettingsSection({super.key});

  /// Narrower than this at normal text size, the actions wrap below the title.
  static const double _actionsBesideTitleWidth = 600;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final profilesState = ref.watch(mapThemeProfilesProvider);
    final strategyTheme = ref.watch(strategyThemeProvider);
    final hasActiveStrategy = ref.watch(strategyProvider).strategyName != null;
    final overridePalette =
        hasActiveStrategy ? strategyTheme.overridePalette : null;
    final defaultId = profilesState.defaultProfileIdForNewStrategies;
    final selectedId = overridePalette != null
        ? null
        : hasActiveStrategy
            ? strategyTheme.profileId ??
                MapThemeProfilesProvider.immutableDefaultProfileId
            : defaultId;
    final customCount =
        profilesState.profiles.where((p) => !p.isBuiltIn).length;
    final canCreate =
        customCount < MapThemeProfilesProvider.customProfilesSoftCap;

    return LayoutBuilder(builder: (context, constraints) {
      final beside = constraints.maxWidth >=
          MediaQuery.textScalerOf(context).scale(_actionsBesideTitleWidth);
      final actions = [
        if (overridePalette != null)
          _SectionAction(
            besideTitle: beside,
            icon: LucideIcons.plus,
            label: l10n.mapThemeSaveAsProfile,
            onPressed: canCreate
                ? () => showMapThemeEditorDialog(
                      context,
                      mode: MapThemeEditorMode.createProfile,
                      initialPalette: overridePalette,
                    )
                : null,
          ),
        if (hasActiveStrategy)
          _SectionAction(
            besideTitle: beside,
            icon: LucideIcons.palette,
            label: l10n.mapThemeCustomize,
            onPressed: () => showMapThemeEditorDialog(
              context,
              mode: MapThemeEditorMode.customizeStrategy,
              initialPalette: ref.read(effectiveMapThemePaletteProvider),
            ),
          ),
        _SectionAction(
          besideTitle: beside,
          icon: LucideIcons.clipboardPaste,
          label: l10n.mapThemeImportProfileCodeAction,
          onPressed: canCreate ? () => _importProfileCode(context, ref) : null,
        ),
      ];
      return SettingsScopeCard(
        title: l10n.mapThemeTitle,
        description: hasActiveStrategy
            ? l10n.mapThemeStrategyDescription
            : l10n.mapThemeLibraryDescription,
        trailing: beside
            ? Row(mainAxisSize: MainAxisSize.min, children: actions)
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!beside) ...[
              const SizedBox(height: 8),
              Wrap(children: actions),
            ],
            const SizedBox(height: 16),
            MapThemeTileGrid(
              children: [
                if (overridePalette != null)
                  MapThemeTile(
                    key: const ValueKey('map-theme-this-strategy'),
                    name: l10n.mapThemeThisStrategyOnlyTag,
                    palette: overridePalette,
                    isSelected: true,
                    onTap: null,
                  ),
                for (final profile in profilesState.profiles)
                  MapThemeTile(
                    key: ValueKey('map-theme-${profile.id}'),
                    name: profile.name,
                    palette: profile.palette,
                    isSelected: selectedId == profile.id,
                    onTap: selectedId == profile.id
                        ? null
                        : hasActiveStrategy
                            ? () => _selectProfile(
                                  context,
                                  ref,
                                  profile: profile,
                                  hasOverride: overridePalette != null,
                                )
                            : () => ref
                                .read(mapThemeProfilesProvider.notifier)
                                .setDefaultProfileForNewStrategies(profile.id),
                    menu: profile.isBuiltIn &&
                            (!hasActiveStrategy || profile.id == defaultId)
                        ? null
                        : _ProfileContextMenuButton(
                            profile: profile,
                            offersNewStrategies:
                                hasActiveStrategy && profile.id != defaultId,
                          ),
                  ),
                NewMapThemeTile(
                  key: const ValueKey('map-theme-new'),
                  label: l10n.mapThemeNewProfile,
                  note: canCreate
                      ? null
                      : l10n.mapThemeCustomCount(
                          customCount,
                          MapThemeProfilesProvider.customProfilesSoftCap,
                        ),
                  onTap: canCreate
                      ? () => showMapThemeEditorDialog(
                            context,
                            mode: MapThemeEditorMode.createProfile,
                            initialPalette:
                                ref.read(effectiveMapThemePaletteProvider),
                          )
                      : null,
                ),
              ],
            ),
          ],
        ),
      );
    });
  }

  Future<void> _importProfileCode(BuildContext context, WidgetRef ref) async {
    final added = await _showImportProfileCodeDialog(context);
    if (added == null || !context.mounted) return;

    final hasActiveStrategy = ref.read(strategyProvider).strategyName != null;
    // The toast outlives this section when Settings closes or the pane
    // changes, so its action reads the app's container, not this ref.
    final container = ProviderScope.containerOf(context, listen: false);
    Settings.showToast(
      message: context.l10n.mapThemeProfileAdded(added.name),
      backgroundColor: Settings.tacticalVioletTheme.primary,
      actionLabel: hasActiveStrategy ? context.l10n.mapThemeUseIt : null,
      onActionPressed: hasActiveStrategy
          ? () => _useImportedProfile(container, added)
          : null,
    );
  }

  Future<void> _selectProfile(
    BuildContext context,
    WidgetRef ref, {
    required MapThemeProfile profile,
    required bool hasOverride,
  }) async {
    if (hasOverride) {
      final confirmed = await _confirmDiscardCustomColors(context, profile);
      if (!confirmed || !context.mounted) return;
    }
    tellEditRefused(
      ref.read(l10nProvider),
      ref
          .read(strategyProvider.notifier)
          .setThemeProfileForCurrentStrategy(profile.id),
    );
  }
}

class _SectionAction extends StatelessWidget {
  const _SectionAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    required this.besideTitle,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool besideTitle;

  @override
  Widget build(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;
    return ShadButton.ghost(
      // Beside the title, no taller than it, so this title sits where the
      // others do.
      height: besideTitle ? 22 : 36,
      // Nothing on the outer side, so the row lines up with the tiles.
      padding: besideTitle
          ? const EdgeInsets.only(left: 16)
          : const EdgeInsets.only(right: 16),
      foregroundColor: theme.mutedForeground,
      hoverForegroundColor: theme.foreground,
      hoverBackgroundColor: Colors.transparent,
      leading: Icon(icon, size: 16),
      enabled: onPressed != null,
      onPressed: onPressed,
      child: Text(label),
    );
  }
}

class _ProfileContextMenuButton extends ConsumerStatefulWidget {
  const _ProfileContextMenuButton({
    required this.profile,
    required this.offersNewStrategies,
  });

  final MapThemeProfile profile;

  /// Whether to offer the profile to new strategies. In the library a click on
  /// the tile already does that.
  final bool offersNewStrategies;

  @override
  ConsumerState<_ProfileContextMenuButton> createState() =>
      _ProfileContextMenuButtonState();
}

class _ProfileContextMenuButtonState
    extends ConsumerState<_ProfileContextMenuButton> {
  final ShadContextMenuController _contextMenuController =
      ShadContextMenuController();

  @override
  void dispose() {
    _contextMenuController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ContextMenuRegion(
      controller: _contextMenuController,
      items: _buildMenuItems(),
      child: ShadIconButton.ghost(
        key: const ValueKey('map-theme-menu'),
        width: _menuButtonSize,
        height: _menuButtonSize,
        icon: Icon(
          LucideIcons.ellipsisVertical,
          size: 18,
          color: Settings.tacticalVioletTheme.mutedForeground,
        ),
        onPressed: () {
          _contextMenuController.toggle();
        },
      ),
    );
  }

  List<ShadContextMenuItem> _buildMenuItems() {
    final l10n = context.l10n;
    return [
      if (widget.offersNewStrategies)
        ShadContextMenuItem(
          leading: const Icon(LucideIcons.star, size: 16),
          onPressed: _setAsDefault,
          child: Text(l10n.mapThemeUseForNewStrategies),
        ),
      if (!widget.profile.isBuiltIn)
        ShadContextMenuItem(
          leading: const Icon(LucideIcons.pencil, size: 16),
          onPressed: _renameProfile,
          child: Text(l10n.commonRename),
        ),
      if (!widget.profile.isBuiltIn)
        ShadContextMenuItem(
          leading: const Icon(LucideIcons.palette, size: 16),
          onPressed: _editProfilePalette,
          child: Text(l10n.mapThemeEditColors),
        ),
      if (!widget.profile.isBuiltIn)
        ShadContextMenuItem(
          leading: const Icon(LucideIcons.copy, size: 16),
          onPressed: _copyProfileCode,
          child: Text(l10n.mapThemeCopyProfileCode),
        ),
      if (!widget.profile.isBuiltIn)
        ShadContextMenuItem(
          leading: Icon(
            LucideIcons.trash2,
            size: 16,
            color: Settings.tacticalVioletTheme.destructive,
          ),
          onPressed: _deleteProfile,
          child: Text(
            l10n.commonDelete,
            style: TextStyle(color: Settings.tacticalVioletTheme.destructive),
          ),
        ),
    ];
  }

  Future<void> _renameProfile() async {
    final l10n = context.l10n;
    final newName = await _showRenameDialog(
      context: context,
      currentName: widget.profile.name,
    );
    if (newName == null || newName.isEmpty || !mounted) return;

    final renamed = await ref
        .read(mapThemeProfilesProvider.notifier)
        .renameProfile(profileId: widget.profile.id, newName: newName);
    if (!renamed) {
      Settings.showToast(
        message: l10n.mapThemeRenameFailed,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
    }
  }

  Future<void> _copyProfileCode() async {
    final l10n = context.l10n;
    try {
      await Clipboard.setData(
        ClipboardData(
          text: MapThemeProfileCode.encode(
            name: widget.profile.name,
            colors: widget.profile.palette.toJson(),
          ),
        ),
      );
    } catch (_) {
      Settings.showToast(
        message: l10n.mapThemeCopyFailed,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
      return;
    }
    if (!mounted) return;

    Settings.showToast(
      message: l10n.mapThemeCodeCopied,
      backgroundColor: Settings.tacticalVioletTheme.primary,
    );
  }

  Future<void> _editProfilePalette() async {
    await showMapThemeEditorDialog(
      context,
      mode: MapThemeEditorMode.editProfile,
      profile: widget.profile,
      initialPalette: widget.profile.palette,
    );
  }

  Future<void> _setAsDefault() async {
    await ref
        .read(mapThemeProfilesProvider.notifier)
        .setDefaultProfileForNewStrategies(widget.profile.id);
    if (!mounted) return;

    Settings.showToast(
      message: context.l10n.mapThemeNewStrategiesUse(widget.profile.name),
      backgroundColor: Settings.tacticalVioletTheme.primary,
    );
  }

  Future<void> _deleteProfile() async {
    await ref.read(mapThemeProfilesProvider.notifier).deleteProfile(
          widget.profile.id,
        );
    if (!mounted) return;

    Settings.showToast(
      message: context.l10n.mapThemeProfileDeleted,
      backgroundColor: Settings.tacticalVioletTheme.primary,
    );
  }
}

const double _menuButtonSize = 26;

class _PaletteSwatches extends StatelessWidget {
  const _PaletteSwatches({required this.palette});

  final MapThemePalette palette;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _Swatch(color: palette.baseColor),
        const SizedBox(width: 4),
        _Swatch(color: palette.detailColor),
        const SizedBox(width: 4),
        _Swatch(color: palette.highlightColor),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: Settings.tacticalVioletTheme.border),
      ),
    );
  }
}

Future<String?> _showRenameDialog({
  required BuildContext context,
  required String currentName,
}) async {
  final controller = TextEditingController(text: currentName);
  return showShadDialog<String>(
    context: context,
    builder: (dialogContext) {
      return ShadDialog(
        title: Text(dialogContext.l10n.mapThemeRenameDialogTitle),
        actions: [
          ShadButton.secondary(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(dialogContext.l10n.commonCancel),
          ),
          ShadButton(
            onPressed: () {
              final trimmed = controller.text.trim();
              Navigator.of(dialogContext).pop(trimmed.isEmpty ? null : trimmed);
            },
            child: Text(dialogContext.l10n.commonRename),
          ),
        ],
        child: Material(
          color: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Consumer(
              builder: (context, ref, _) {
                return CustomTextField(
                  controller: controller,
                  hintText: context.l10n.mapThemeProfileNameHint,
                );
              },
            ),
          ),
        ),
      );
    },
  );
}

/// Turns a shared profile code into a new custom profile. Returns the
/// profile it added, or null when nothing was added.
Future<MapThemeProfile?> _showImportProfileCodeDialog(
  BuildContext context,
) async {
  // A code already on the clipboard fills the field, so the usual import is
  // Import profile code, then Add profile.
  // Reading it can fail (a browser can deny it); the field still works.
  String? clipboardCode;
  try {
    final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
    clipboardCode = MapThemeProfileCode.find(clipboard?.text ?? '');
  } catch (_) {}
  if (!context.mounted) return null;

  return showShadDialog<MapThemeProfile>(
    context: context,
    builder: (_) => _ImportProfileCodeDialog(clipboardCode: clipboardCode),
  );
}

class _ImportProfileCodeDialog extends ConsumerStatefulWidget {
  const _ImportProfileCodeDialog({required this.clipboardCode});

  final String? clipboardCode;

  @override
  ConsumerState<_ImportProfileCodeDialog> createState() =>
      _ImportProfileCodeDialogState();
}

class _ImportProfileCodeDialogState
    extends ConsumerState<_ImportProfileCodeDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.clipboardCode ?? '');
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;
    final result = MapThemeProfileCode.parse(_controller.text);
    final code = result is MapThemeProfileCodeValid ? result : null;
    final duplicate = code == null
        ? null
        : ref
            .watch(mapThemeProfilesProvider)
            .profiles
            .where((profile) => profile.palette == code.toPalette())
            .firstOrNull;

    final l10n = context.l10n;
    final (String? message, bool isError) = switch (result) {
      MapThemeProfileCodeEmpty() => (null, false),
      MapThemeProfileCodeInvalid() => (
          l10n.mapThemeCodeInvalid,
          true,
        ),
      MapThemeProfileCodeIncomplete() => (
          l10n.mapThemeCodeIncomplete,
          true,
        ),
      MapThemeProfileCodeNewerVersion() => (
          l10n.mapThemeCodeNewerVersion,
          true,
        ),
      MapThemeProfileCodeValid() when duplicate != null => (
          l10n.mapThemeCodeDuplicate(duplicate.name),
          false,
        ),
      MapThemeProfileCodeValid() => (
          _controller.text == widget.clipboardCode
              ? l10n.mapThemeCodePastedFromClipboard
              : null,
          false,
        ),
    };
    final canAdd = code != null && duplicate == null && !_adding;

    return ShadDialog(
      title: Text(l10n.mapThemeImportDialogTitle),
      description: Text(l10n.mapThemeImportDialogDescription),
      actions: [
        ShadButton.secondary(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        ShadButton(
          enabled: canAdd,
          onPressed: canAdd ? () => _add(code) : null,
          child: Text(l10n.mapThemeAddProfile),
        ),
      ],
      child: Material(
        color: Colors.transparent,
        child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 8),
              CustomTextField(
                controller: _controller,
                hintText: l10n.mapThemeCodeHint,
                hasError: isError,
                autofocus: widget.clipboardCode == null,
                onSubmitted: (_) {
                  if (canAdd) _add(code);
                },
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 16),
                child: message == null
                    ? null
                    : Text(
                        message,
                        style: ShadTheme.of(context).textTheme.small.copyWith(
                              fontSize: 12,
                              color: isError
                                  ? theme.destructive
                                  : theme.mutedForeground,
                            ),
                      ),
              ),
              const SizedBox(height: 8),
              _ProfileCodePreview(code: code),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _add(MapThemeProfileCodeValid code) async {
    setState(() => _adding = true);
    MapThemeProfile? created;
    try {
      created = await ref.read(mapThemeProfilesProvider.notifier).createProfile(
            name: code.name,
            palette: code.toPalette(),
          );
    } catch (_) {
      created = null;
    }
    if (!mounted) return;
    if (created == null) {
      setState(() => _adding = false);
      Settings.showToast(
        message: context.l10n.mapThemeAddFailed,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
      return;
    }
    Navigator.of(context).pop(created);
  }
}

/// The open map drawn in the pasted colors, so the importer sees what they
/// are adding before they add it.
class _ProfileCodePreview extends ConsumerWidget {
  const _ProfileCodePreview({required this.code});

  final MapThemeProfileCodeValid? code;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const theme = Settings.tacticalVioletTheme;
    final mapState = ref.watch(mapProvider);
    final mapAsset =
        'assets/maps/${Maps.mapNames[mapState.currentMap]}_map${mapState.isAttack ? "" : "_defense"}.svg';
    final code = this.code;

    return Container(
      height: 250,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.border),
        gradient: RadialGradient(
          radius: 1.5,
          colors: [theme.card, theme.background],
        ),
      ),
      child: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                const Positioned.fill(
                  child: Padding(
                    padding: EdgeInsets.all(4),
                    child: DotGrid(),
                  ),
                ),
                if (code == null)
                  Center(
                    child: Text(
                      context.l10n.mapThemePreviewEmpty,
                      style: ShadTheme.of(context).textTheme.small.copyWith(
                            color: theme.mutedForeground,
                          ),
                    ),
                  )
                else
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: CanonicalMapArtwork(
                        map: mapState.currentMap,
                        isAttack: mapState.isAttack,
                        child: AssetSvg(
                          mapAsset,
                          colorMapper:
                              MapSvgColorMapper.forPalette(code.toPalette()),
                          fit: BoxFit.contain,
                          semanticsLabel: context.l10n.mapThemePreviewSemantics,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (code != null)
            Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: theme.card.withValues(alpha: 0.92),
                border: Border(top: BorderSide(color: theme.border)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(code.name, overflow: TextOverflow.ellipsis),
                  ),
                  _PaletteSwatches(palette: code.toPalette()),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

Future<bool> _confirmDiscardCustomColors(
  BuildContext context,
  MapThemeProfile profile,
) {
  return ConfirmAlertDialog.show(
    context: context,
    title: context.l10n.mapThemeDiscardCustomTitle,
    content: context.l10n.mapThemeDiscardCustomBody(profile.name),
    confirmText: context.l10n.commonDiscard,
    isDestructive: true,
  );
}

/// The "Use it" action on an import toast: applies [profile] to the open
/// strategy, asking first when that would discard its custom colors.
Future<void> _useImportedProfile(
  ProviderContainer container,
  MapThemeProfile profile,
) async {
  if (container.read(strategyProvider).strategyName == null) return;
  if (container.read(strategyThemeProvider).overridePalette != null) {
    final context = appNavigatorKey.currentContext;
    if (context == null) return;
    final confirmed = await _confirmDiscardCustomColors(context, profile);
    if (!confirmed) return;
  }
  // The toast outlives the profile if it was deleted in the meantime; never
  // point the strategy at a profile that no longer exists.
  final stillThere = container
      .read(mapThemeProfilesProvider)
      .profiles
      .any((existing) => existing.id == profile.id);
  if (!stillThere) {
    Settings.showToast(
      message: container.read(l10nProvider).mapThemeProfileWasDeleted(
            profile.name,
          ),
      backgroundColor: Settings.tacticalVioletTheme.destructive,
    );
    return;
  }
  tellEditRefused(
    container.read(l10nProvider),
    container
        .read(strategyProvider.notifier)
        .setThemeProfileForCurrentStrategy(profile.id),
  );
}

extension on MapThemeProfileCodeValid {
  MapThemePalette toPalette() => MapThemePalette.fromJson(colors);
}
