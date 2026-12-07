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
import 'package:icarus/widgets/settings_scope_card.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// The single home for map themes: pick the open strategy's theme, manage
/// profiles, and jump into the live editor. Every path routes through
/// [showMapThemeEditorDialog].
class MapThemeSettingsSection extends ConsumerWidget {
  const MapThemeSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final customCount = ref
        .watch(mapThemeProfilesProvider)
        .profiles
        .where((p) => !p.isBuiltIn)
        .length;

    return SettingsScopeCard(
      title: context.l10n.mapThemeTitle,
      trailing: Text(
        context.l10n.mapThemeCustomCount(
          customCount,
          MapThemeProfilesProvider.customProfilesSoftCap,
        ),
        style: ShadTheme.of(context).textTheme.small.copyWith(
              color: Settings.tacticalVioletTheme.mutedForeground,
            ),
      ),
      child: const _ThemeProfilesList(),
    );
  }
}

class _ThemeProfilesList extends ConsumerWidget {
  const _ThemeProfilesList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profilesState = ref.watch(mapThemeProfilesProvider);
    final strategyTheme = ref.watch(strategyThemeProvider);
    final hasActiveStrategy = ref.watch(strategyProvider).strategyName != null;

    final overridePalette =
        hasActiveStrategy ? strategyTheme.overridePalette : null;
    final activeProfileId = !hasActiveStrategy || overridePalette != null
        ? null
        : (strategyTheme.profileId ??
            MapThemeProfilesProvider.immutableDefaultProfileId);
    final customCount =
        profilesState.profiles.where((p) => !p.isBuiltIn).length;
    final canCreate =
        customCount < MapThemeProfilesProvider.customProfilesSoftCap;
    final l10n = context.l10n;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        if (overridePalette != null) ...[
          _ProfileListRow(
            title: l10n.mapThemeCustomRowTitle,
            tags: [l10n.mapThemeThisStrategyOnlyTag],
            palette: overridePalette,
            isSelected: true,
            onTap: null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ShadButton.ghost(
                  size: ShadButtonSize.sm,
                  enabled: canCreate,
                  onPressed: canCreate
                      ? () => showMapThemeEditorDialog(
                            context,
                            mode: MapThemeEditorMode.createProfile,
                            initialPalette: overridePalette,
                          )
                      : null,
                  child: Text(l10n.mapThemeSaveAsProfile),
                ),
                const SizedBox(width: 4),
                ShadButton.ghost(
                  size: ShadButtonSize.sm,
                  onPressed: () => showMapThemeEditorDialog(
                    context,
                    mode: MapThemeEditorMode.customizeStrategy,
                    initialPalette: overridePalette,
                  ),
                  child: Text(l10n.commonEdit),
                ),
              ],
            ),
          ),
          const SizedBox(height: 2),
        ],
        for (final profile in profilesState.profiles) ...[
          _ProfileListRow(
            title: profile.name,
            tags: [
              if (profile.id == profilesState.defaultProfileIdForNewStrategies)
                l10n.mapThemeDefaultTag,
              if (profile.isBuiltIn) l10n.mapThemeBuiltInTag,
            ],
            palette: profile.palette,
            isSelected: activeProfileId == profile.id,
            onTap: hasActiveStrategy
                ? () => _selectProfile(
                      context,
                      ref,
                      profile: profile,
                      hasOverride: overridePalette != null,
                    )
                : null,
            trailing: _profileRowTrailing(
              context,
              ref,
              profile: profile,
              isActive: activeProfileId == profile.id,
              isDefault:
                  profile.id == profilesState.defaultProfileIdForNewStrategies,
            ),
          ),
          const SizedBox(height: 2),
        ],
        _AddProfileRow(
          icon: LucideIcons.plus,
          label: l10n.mapThemeNewProfile,
          enabled: canCreate,
          onTap: () => showMapThemeEditorDialog(
            context,
            mode: MapThemeEditorMode.createProfile,
            initialPalette: ref.read(effectiveMapThemePaletteProvider),
          ),
        ),
        _AddProfileRow(
          icon: LucideIcons.clipboardPaste,
          label: l10n.mapThemeImportProfileCodeAction,
          enabled: canCreate,
          onTap: () => _importProfileCode(context, ref),
        ),
      ],
    );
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

  Widget? _profileRowTrailing(
    BuildContext context,
    WidgetRef ref, {
    required MapThemeProfile profile,
    required bool isActive,
    required bool isDefault,
  }) {
    final children = <Widget>[
      if (isActive)
        ShadButton.ghost(
          size: ShadButtonSize.sm,
          onPressed: () => showMapThemeEditorDialog(
            context,
            mode: MapThemeEditorMode.customizeStrategy,
            initialPalette: ref.read(effectiveMapThemePaletteProvider),
          ),
          child: Text(context.l10n.mapThemeCustomize),
        ),
      if (!(profile.isBuiltIn && isDefault))
        _ProfileContextMenuButton(profile: profile, isDefault: isDefault),
    ];
    if (children.isEmpty) return null;
    if (children.length == 1) return children.single;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        children.first,
        const SizedBox(width: 4),
        ...children.skip(1),
      ],
    );
  }
}

class _AddProfileRow extends StatelessWidget {
  const _AddProfileRow({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: enabled ? onTap : null,
        mouseCursor:
            enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        borderRadius: BorderRadius.circular(8),
        hoverColor: theme.secondary.withValues(alpha: 0.45),
        splashFactory: NoSplash.splashFactory,
        child: Opacity(
          opacity: enabled ? 1 : 0.5,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  child: Icon(
                    icon,
                    size: 15,
                    color: theme.mutedForeground,
                  ),
                ),
                Text(
                  label,
                  style: ShadTheme.of(context).textTheme.small.copyWith(
                        color: theme.mutedForeground,
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProfileContextMenuButton extends ConsumerStatefulWidget {
  const _ProfileContextMenuButton({
    required this.profile,
    required this.isDefault,
  });

  final MapThemeProfile profile;
  final bool isDefault;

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
      child: ShadIconButton.secondary(
        width: 26,
        height: 26,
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
      if (!widget.isDefault)
        ShadContextMenuItem(
          leading: const Icon(LucideIcons.star, size: 16),
          onPressed: _setAsDefault,
          child: Text(l10n.mapThemeSetAsDefault),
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
      message: context.l10n.mapThemeDefaultUpdated,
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

class _ProfileListRow extends StatelessWidget {
  const _ProfileListRow({
    required this.title,
    required this.palette,
    required this.isSelected,
    required this.onTap,
    this.tags = const [],
    this.trailing,
  });

  final String title;
  final MapThemePalette palette;
  final bool isSelected;
  final List<String> tags;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        mouseCursor:
            onTap == null ? SystemMouseCursors.basic : SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(8),
        hoverColor: theme.secondary.withValues(alpha: 0.45),
        highlightColor: theme.secondary.withValues(alpha: 0.6),
        splashFactory: NoSplash.splashFactory,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: isSelected
                ? theme.secondary.withValues(alpha: 0.9)
                : Colors.transparent,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                if (onTap != null || isSelected)
                  SizedBox(
                    width: 22,
                    child: isSelected
                        ? Icon(
                            LucideIcons.check,
                            size: 15,
                            color: theme.primary,
                          )
                        : null,
                  ),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (tags.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            tags.join(' · '),
                            overflow: TextOverflow.ellipsis,
                            style:
                                ShadTheme.of(context).textTheme.small.copyWith(
                                      color: theme.mutedForeground,
                                      fontSize: 12,
                                    ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _PaletteSwatches(palette: palette),
                if (trailing != null) ...[
                  const SizedBox(width: 4),
                  trailing!,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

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
