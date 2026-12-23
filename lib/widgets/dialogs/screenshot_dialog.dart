import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/form_factor.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/screenshot/caption_export_layout.dart';
import 'package:icarus/screenshot/capture_images.dart';
import 'package:icarus/screenshot/page_screenshot.dart';
import 'package:icarus/screenshot/refused_captions_watch.dart';
import 'package:icarus/screenshot/save_screenshots.dart';
import 'package:icarus/screenshot/screenshot_view.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/services/export_save_path.dart';
import 'package:icarus/services/video_export/video_export_errors.dart';
import 'package:icarus/services/video_export/video_export_source.dart';
import 'package:icarus/strategy/strategy_import_export.dart';
import 'package:path/path.dart' as p;
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:icarus/widgets/loading_spinner.dart';

/// Draws the thumbnails the screenshot dialog shows (see
/// [renderPageThumbnails]). Tests replace it: the real one renders offscreen
/// in real time.
typedef PageThumbnailer = Future<void> Function(
  WidgetRef ref, {
  required Set<String> pageIds,
  required void Function(String pageId, ui.Image image) onThumbnail,
  required void Function(Set<String> pageIds, Object error) onUnavailable,
  required bool Function() isCancelled,
  bool includeCaptions,
  void Function(String pageId, CaptionExportLayout layout)? onCaptions,
});

final pageThumbnailerProvider =
    Provider<PageThumbnailer>((ref) => renderPageThumbnails);

/// What the camera opens: every page as a thumbnail to tick, whether to
/// leave the background out, and then the save itself, with its progress,
/// in the same dialog. The page on the canvas starts ticked, so the usual
/// shot is the camera and then Enter; the background choice is remembered.
///
/// The dialog stays up until the screenshots are written or the save is
/// given up, and only Stop ends a capture that is running.
class ScreenshotDialog extends ConsumerStatefulWidget {
  const ScreenshotDialog({super.key});

  @override
  ConsumerState<ScreenshotDialog> createState() => _ScreenshotDialogState();
}

class _ScreenshotDialogState extends ConsumerState<ScreenshotDialog> {
  static const double _gridWidth = 712;
  static const double _singleWidth = 372;
  static const double _gap = 12;

  late final List<VideoExportPageChoice> _pages;
  late final String? _openPageId;
  final Set<String> _selected = {};
  final Map<String, ui.Image> _thumbnails = {};
  final Set<String> _unavailable = {};

  /// Pages whose captions can't be placed, while they're included.
  final Set<String> _captionMisfits = {};

  /// Checks a refused page again once it changes.
  late final _refusedWatch = RefusedCaptionsWatch(
    ref,
    onChange: () => _renderPreviews(
      ref.read(appPreferencesProvider).includeScreenshotCaptions,
    ),
  );

  /// Which round of previews is wanted. The Include captions box asks for a
  /// new one, and what an older one still delivers is dropped.
  int _previewRun = 0;
  Future<void> _previews = Future.value();

  /// From the click on Save until the dialog closes, or the folder dialog is
  /// dismissed: a second press meanwhile would start a second save.
  bool _busy = false;

  /// The pages being saved, in page order, once capturing has begun.
  List<String>? _saving;

  /// How many of [_saving] are captured.
  int _captured = 0;

  /// Whether the page being captured has been held up by its pictures.
  bool _waitingForPictures = false;

  /// Whether this save can be stopped: the open page alone captures in one
  /// go, with nothing between to stop at.
  bool _stoppable = false;
  bool _stopping = false;
  bool _closed = false;

  bool get _single => _pages.length == 1;

  @override
  void initState() {
    super.initState();
    _openPageId = ref.read(strategyPageSessionProvider).activePageId;
    final pages = videoExportPageChoices(ref);
    // Before a cloud strategy's pages arrive, the open page is all there is.
    _pages = pages.isEmpty && _openPageId != null
        ? [(id: _openPageId, name: '')]
        : pages;
    if (_pages.any((page) => page.id == _openPageId)) {
      _selected.add(_openPageId!);
    }
    _renderPreviews(ref.read(appPreferencesProvider).includeScreenshotCaptions);
  }

  /// Draws every page's preview, once any older round has stopped: captures
  /// run one at a time.
  void _renderPreviews(bool includeCaptions) {
    final run = ++_previewRun;
    bool stale() => !mounted || run != _previewRun;
    // A save renders the pages again at full size; the previews give way.
    bool cancelled() => stale() || _saving != null;
    final thumbnailer = ref.read(pageThumbnailerProvider);
    _previews = _previews.whenComplete(() {
      if (cancelled()) return null;
      final checked = _refusedWatch.checkStarting();
      return thumbnailer(
        ref,
        pageIds: {for (final page in _pages) page.id},
        includeCaptions: includeCaptions,
        onThumbnail: (pageId, image) {
          if (stale()) {
            image.dispose();
          } else {
            _showThumbnail(pageId, image);
          }
        },
        onCaptions: (pageId, layout) {
          if (stale()) return;
          setState(() {
            if (layout.fits) {
              _captionMisfits.remove(pageId);
            } else {
              _captionMisfits.add(pageId);
            }
          });
          _refusedWatch.watch(_captionMisfits, checked: checked);
        },
        onUnavailable: (pageIds, _) {
          if (stale()) return;
          setState(() => _unavailable.addAll(pageIds));
        },
        isCancelled: cancelled,
      );
    });
    unawaited(_previews);
  }

  void _setIncludeCaptions(bool value) {
    setState(_captionMisfits.clear);
    _refusedWatch.watch(_captionMisfits);
    _renderPreviews(value);
    unawaited(
      ref
          .read(appPreferencesProvider.notifier)
          .setIncludeScreenshotCaptions(value),
    );
  }

  /// Why Save is off: the first ticked page whose captions can't be placed.
  String? get _captionRefusal {
    for (final (index, page) in _pages.indexed) {
      if (_selected.contains(page.id) && _captionMisfits.contains(page.id)) {
        return captionsDontFitMessage(context.l10n, _single ? null : index + 1);
      }
    }
    return null;
  }

  @override
  void dispose() {
    _refusedWatch.dispose();
    for (final image in _thumbnails.values) {
      image.dispose();
    }
    super.dispose();
  }

  void _showThumbnail(String pageId, ui.Image image) {
    if (!mounted) {
      image.dispose();
      return;
    }
    setState(() {
      _thumbnails.remove(pageId)?.dispose();
      _thumbnails[pageId] = image;
    });
  }

  void _toggle(String pageId) => setState(() {
        if (!_selected.remove(pageId)) _selected.add(pageId);
      });

  bool get _allSelected => _selected.length == _pages.length;

  void _toggleAll() => setState(() {
        if (_allSelected) {
          _selected.clear();
        } else {
          _selected.addAll(_pages.map((page) => page.id));
        }
      });

  /// Captures the ticked pages. The open page alone is drawn as it is on
  /// screen; several are read as saved and go into a folder the user picks
  /// (desktop) or one .zip download (the browser).
  Future<void> _save() async {
    if (_busy || _selected.isEmpty || _captionRefusal != null) return;
    final strategy = ref.read(strategyProvider);
    if (strategy.strategyId == null) return;
    final l10n = context.l10n;
    final strategyName =
        strategy.strategyName ?? l10n.screenshotDialogDefaultFileName;
    final pageIds = {..._selected};
    // The page on the canvas now, which a teammate's delete can change while
    // the dialog is up: a ticked page that is no longer it is read as saved.
    final openPageOnly = pageIds.length == 1 &&
        pageIds.single == ref.read(strategyPageSessionProvider).activePageId;
    _busy = true;

    // Where several go is settled first, so a dismissed dialog costs
    // nothing and the choice stays open.
    String? folder;
    if (pageIds.length > 1 && !kIsWeb) {
      try {
        folder = await FilePicker.platform.getDirectoryPath(
          dialogTitle: l10n.screenshotDialogChooseFolder,
        );
      } catch (error, stackTrace) {
        _busy = false;
        AppErrorReporter.reportError(
          l10n.screenshotDialogFolderPickerFailed,
          error: error,
          stackTrace: stackTrace,
          source: 'ScreenshotDialog.save',
        );
        return;
      }
      if (folder == null || !mounted) {
        _busy = false;
        return;
      }
    }

    setState(() {
      _saving = [
        for (final page in _pages)
          if (pageIds.contains(page.id)) page.id,
      ];
      _stoppable = !openPageOnly;
    });
    try {
      if (openPageOnly) {
        final png = await captureEditorPage(
          ref,
          onWaitingForPictures: _sayWaitingForPictures,
        );
        if (mounted) setState(() => _setCaptured(1));
        // Desktop asks where to save and writes the bytes there; the
        // browser downloads them.
        await saveExportBytes(
          l10n,
          '${sanitizeStrategyFileName(strategyName)}.png',
          png,
        );
        return;
      }
      final shots = await captureStrategyPages(
        ref,
        pageIds: pageIds,
        transparentBackground:
            ref.read(appPreferencesProvider).transparentScreenshotBackground,
        includeCaptions:
            ref.read(appPreferencesProvider).includeScreenshotCaptions,
        onPage: (page, _) {
          if (mounted) setState(() => _setCaptured(page - 1));
        },
        onWaitingForPictures: _sayWaitingForPictures,
        isCancelled: () => _stopping,
      );
      // A stop that landed during the last page still wins.
      if (_stopping) throw VideoExportCancelled();
      if (mounted) setState(() => _setCaptured(shots.length));
      if (shots.length == 1) {
        await saveExportBytes(
          l10n,
          pageScreenshotFileName(strategyName, shots.single),
          shots.single.png,
        );
      } else if (folder != null) {
        await writeScreenshotsToFolder(folder, strategyName, shots);
        Settings.showToast(
          message: l10n.screenshotDialogSavedToFolder(
            shots.length,
            p.basename(folder),
          ),
          backgroundColor: Settings.tacticalVioletTheme.primary,
        );
      } else {
        await FilePicker.platform.saveFile(
          type: FileType.custom,
          fileName: '${sanitizeStrategyFileName(strategyName)}.zip',
          allowedExtensions: ['zip'],
          bytes: zipScreenshots(strategyName, shots),
        );
      }
    } on VideoExportCancelled {
      Settings.showToast(
        message: l10n.screenshotDialogCancelled,
        backgroundColor: Settings.tacticalVioletTheme.primary,
      );
    } on VideoExportNotSynced catch (error, stackTrace) {
      _reportWarning(error.userMessage(l10n), error, stackTrace);
    } on VideoExportPagesChanged catch (error, stackTrace) {
      _reportWarning(error.userMessage(l10n), error, stackTrace);
    } on CaptureImagesUnavailable catch (error, stackTrace) {
      _reportWarning(error.userMessage(l10n), error, stackTrace);
    } on CaptionsDontFit catch (error, stackTrace) {
      _reportWarning(error.userMessage(l10n), error, stackTrace);
    } catch (error, stackTrace) {
      AppErrorReporter.reportError(
        pageIds.length > 1
            ? l10n.screenshotDialogExportFailedMany
            : l10n.screenshotDialogExportFailedOne,
        error: error,
        stackTrace: stackTrace,
        source: 'ScreenshotDialog.save',
      );
    } finally {
      _close();
    }
  }

  void _setCaptured(int count) {
    _captured = count;
    _waitingForPictures = false;
  }

  void _sayWaitingForPictures() {
    if (mounted) setState(() => _waitingForPictures = true);
  }

  void _reportWarning(String message, Object error, StackTrace stackTrace) =>
      AppErrorReporter.reportWarning(
        message,
        error: error,
        stackTrace: stackTrace,
        source: 'ScreenshotDialog.save',
        promptUser: true,
      );

  /// Closes this dialog's own route, even when another dialog has opened
  /// above it meanwhile, as the debug log (F12) does.
  void _close() {
    if (_closed || !mounted) return;
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    _closed = true;
    final navigator = Navigator.of(context);
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final transparent = ref.watch(appPreferencesProvider
        .select((value) => value.transparentScreenshotBackground));
    final includeCaptions = ref.watch(appPreferencesProvider
        .select((value) => value.includeScreenshotCaptions));
    final dotOpacity = ref.watch(
        appPreferencesProvider.select((value) => value.backgroundDotOpacity));
    final refusal = _captionRefusal;
    final saving = _saving != null;
    final count = _selected.length;
    final l10n = context.l10n;

    final title = switch ((saving, count > 1)) {
      (true, true) => l10n.screenshotDialogSavingManyTitle,
      (true, false) => l10n.screenshotDialogSavingOneTitle,
      (false, _) when _single => l10n.screenshotDialogSaveOneTitle,
      _ => l10n.screenshotDialogSaveManyTitle,
    };

    final phone = FormFactor.of(context) == FormFactor.phone;
    final designWidth = _single ? _singleWidth : _gridWidth;
    final width = phone
        ? math.min(
            designWidth,
            MediaQuery.sizeOf(context).width -
                MediaQuery.paddingOf(context).horizontal -
                48,
          )
        : designWidth;
    final columns = _pages.length <= 4 || width < 480 ? 2 : 3;
    final tileWidth =
        _single ? width : (width - _gap * (columns - 1)) / columns;
    final tiles = [
      for (final (index, page) in _pages.indexed)
        SizedBox(
          width: tileWidth,
          child: _PageTile(
            name: page.name,
            number: _single ? null : index + 1,
            thumbnail: _thumbnails[page.id],
            unavailable: _unavailable.contains(page.id),
            transparent: transparent,
            dotOpacity: dotOpacity,
            selected: _single || _selected.contains(page.id),
            showCheckbox: !_single && !saving,
            status: _statusOf(l10n, page.id),
            captured: _isCaptured(page.id),
            onTap: _single || saving ? null : () => _toggle(page.id),
          ),
        ),
    ];

    final transparentToggle = ShadCheckbox(
      value: transparent,
      enabled: !saving,
      onChanged: (value) => ref
          .read(appPreferencesProvider.notifier)
          .setTransparentScreenshotBackground(value),
      label: Text(l10n.screenshotDialogTransparentBackground),
    );
    final captionsToggle = ShadCheckbox(
      value: includeCaptions,
      enabled: !saving,
      onChanged: _setIncludeCaptions,
      label: Text(l10n.screenshotDialogIncludeCaptions),
      sublabel: refusal == null
          ? Text(l10n.screenshotDialogIncludeCaptionsDescription)
          : Text(
              refusal,
              style: TextStyle(color: theme.colorScheme.destructive),
            ),
    );
    final toggles = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        transparentToggle,
        const SizedBox(height: 12),
        captionsToggle,
      ],
    );
    final cancel = ShadButton.secondary(
      onPressed: () => Navigator.of(context).maybePop(),
      child: Text(l10n.commonCancel),
    );
    final save = ShadButton(
      autofocus: true,
      enabled: count > 0 && refusal == null,
      onPressed: _save,
      leading: const Icon(LucideIcons.camera, size: 16),
      child: Text(count > 1
          ? l10n.screenshotDialogSaveManyButton(count)
          : l10n.screenshotDialogSaveOneButton),
    );

    final Widget footer;
    if (saving) {
      final total = _saving!.length;
      footer = Row(
        children: [
          Expanded(
            child: ShadProgress(
              value:
                  _stoppable || _captured == total ? _captured / total : null,
              minHeight: 8,
            ),
          ),
          if (_stoppable && _captured < total) ...[
            const SizedBox(width: 16),
            ShadButton.destructive(
              onPressed:
                  _stopping ? null : () => setState(() => _stopping = true),
              child: Text(_stopping
                  ? l10n.screenshotDialogStoppingButton
                  : l10n.screenshotDialogStop),
            ),
          ],
        ],
      );
    } else if (phone || _single) {
      final buttons = Row(
        children: [
          cancel,
          const SizedBox(width: 8),
          Expanded(child: save),
        ],
      );
      footer = phone
          ? buttons
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                toggles,
                const SizedBox(height: 16),
                buttons,
              ],
            );
    } else {
      footer = Row(
        children: [
          Expanded(child: toggles),
          const SizedBox(width: 16),
          cancel,
          const SizedBox(width: 8),
          save,
        ],
      );
    }

    // A tile row is its thumbnail, the gap, and its label.
    final rowHeight = tileWidth * 9 / 16 + 8 + 20;
    final grid = Wrap(spacing: _gap, runSpacing: 16, children: tiles);
    return PopScope(
      canPop: !saving,
      child: ShadDialog(
        constraints: BoxConstraints(
          maxWidth: designWidth + 48,
        ),
        expandActionsWhenTiny: !phone,
        actions: [
          if (phone)
            SizedBox(
              width: width,
              child: Material(color: Colors.transparent, child: footer),
            ),
        ],
        closeIcon: saving ? const SizedBox.shrink() : null,
        title: Row(
          children: [
            Expanded(child: Text(title)),
            if (!_single && !saving)
              ShadButton.ghost(
                size: ShadButtonSize.sm,
                onPressed: _toggleAll,
                child: Text(_allSelected
                    ? l10n.screenshotDialogClearAll
                    : l10n.screenshotDialogSelectAll),
              ),
            // Clear of the close button in the corner.
            const SizedBox(width: 16),
          ],
        ),
        // The tiles' hover and the checkboxes' ink need a Material.
        child: Material(
          color: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (phone)
                  grid
                else
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: rowHeight * 3 + 16 * 2,
                    ),
                    child: SingleChildScrollView(child: grid),
                  ),
                if (!phone || !saving) ...[
                  const SizedBox(height: 24),
                  DefaultTextStyle.merge(
                    style: TextStyle(color: theme.colorScheme.foreground),
                    child: phone ? toggles : footer,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// What a tile says while the save runs: captured, capturing, or nothing
  /// for a page waiting its turn or left out.
  String? _statusOf(AppLocalizations l10n, String pageId) {
    final order = _saving;
    if (order == null) return null;
    final index = order.indexOf(pageId);
    if (index < 0) return null;
    if (index < _captured) return l10n.screenshotDialogCaptured;
    if (index == _captured) {
      if (_stopping) return l10n.screenshotDialogStoppingStatus;
      return _waitingForPictures
          ? l10n.screenshotDialogWaitingForPictures
          : l10n.screenshotDialogCapturing;
    }
    return null;
  }

  bool _isCaptured(String pageId) {
    final index = _saving?.indexOf(pageId) ?? -1;
    return index >= 0 && index < _captured;
  }
}

/// One page in the screenshot dialog: its thumbnail over the background it
/// will save with, a checkbox to tick it, and its number and name.
class _PageTile extends StatefulWidget {
  const _PageTile({
    required this.name,
    required this.number,
    required this.thumbnail,
    required this.unavailable,
    required this.transparent,
    required this.dotOpacity,
    required this.selected,
    required this.showCheckbox,
    required this.status,
    required this.captured,
    required this.onTap,
  });

  final String name;

  /// Null when the strategy has only this page.
  final int? number;
  final ui.Image? thumbnail;

  /// The page could not be drawn; it can still be saved, which says why if
  /// it fails again.
  final bool unavailable;
  final bool transparent;
  final double dotOpacity;
  final bool selected;
  final bool showCheckbox;
  final String? status;

  /// Whether [status] says the page is captured.
  final bool captured;
  final VoidCallback? onTap;

  @override
  State<_PageTile> createState() => _PageTileState();
}

class _PageTileState extends State<_PageTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final thumbnail = widget.thumbnail;
    final borderColor = widget.selected && widget.number != null
        ? colors.primary
        : _hovered && widget.onTap != null
            ? colors.input
            : colors.border;

    final picture = Stack(
      fit: StackFit.expand,
      children: [
        if (widget.transparent)
          const CustomPaint(painter: _CheckerPainter())
        else
          FittedBox(
            fit: BoxFit.fill,
            child: SizedBox.fromSize(
              size: CoordinateSystem.screenShotSize,
              child: ScreenshotBackdrop(dotOpacity: widget.dotOpacity),
            ),
          ),
        if (thumbnail != null)
          RawImage(image: thumbnail, fit: BoxFit.fill)
        else if (widget.unavailable)
          Center(
            child: Icon(
              LucideIcons.imageOff,
              size: 18,
              color: colors.mutedForeground,
            ),
          )
        else
          Center(
            child: SizedBox.square(
              dimension: 16,
              child: LoadingSpinner(
                strokeWidth: 1.8,
                color: colors.mutedForeground,
              ),
            ),
          ),
      ],
    );

    final status = widget.status;
    final tile = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: 16 / 9,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Settings.easeOut,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: borderColor),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 150),
                    curve: Settings.easeOut,
                    opacity: widget.selected ? 1 : 0.55,
                    child: picture,
                  ),
                  if (widget.showCheckbox)
                    Positioned(
                      left: 10,
                      top: 10,
                      child: ShadCheckbox(
                        value: widget.selected,
                        onChanged: (_) => widget.onTap?.call(),
                      ),
                    ),
                  if (status != null)
                    Positioned(
                      left: 10,
                      top: 10,
                      child: _StatusChip(
                        text: status,
                        done: widget.captured,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            if (widget.number case final number?) ...[
              SizedBox(
                width: 14,
                child: Text(
                  '$number',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: colors.mutedForeground,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: Text(
                widget.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  color: widget.selected
                      ? colors.foreground
                      : colors.mutedForeground,
                ),
              ),
            ),
          ],
        ),
      ],
    );

    if (widget.onTap == null) return tile;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: tile,
      ),
    );
  }
}

/// Where a page is in a save: captured, or being captured now.
class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.text, required this.done});

  final String text;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final ink = done ? colors.mutedForeground : colors.foreground;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colors.background.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (done)
            Icon(LucideIcons.check, size: 12, color: ink)
          else
            SizedBox.square(
              dimension: 10,
              child: LoadingSpinner(
                strokeWidth: 1.5,
                color: ink,
              ),
            ),
          const SizedBox(width: 6),
          Text(text, style: TextStyle(fontSize: 12, color: ink)),
        ],
      ),
    );
  }
}

class _CheckerPainter extends CustomPainter {
  const _CheckerPainter();

  static const double _square = 8;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = Settings.transparencyCheckerDark,
    );
    final light = Paint()..color = Settings.transparencyCheckerLight;
    for (var y = 0.0; y < size.height; y += _square) {
      final odd = (y / _square).round().isOdd;
      for (var x = odd ? _square : 0.0; x < size.width; x += _square * 2) {
        canvas.drawRect(Rect.fromLTWH(x, y, _square, _square), light);
      }
    }
  }

  @override
  bool shouldRepaint(_CheckerPainter oldDelegate) => false;
}
