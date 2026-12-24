import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/in_app_debug_provider.dart';
import 'package:icarus/services/app_assets.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/services/browser_url.dart' show reloadBrowserPage;
import 'package:icarus/startup/startup_watch.dart';
import 'package:icarus/widgets/press_scale.dart';
import 'package:icarus/widgets/store_waits_gate.dart';
import 'package:icarus/widgets/window_chrome.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:window_manager/window_manager.dart';

void showStartupScreen(
  ValueListenable<StartupTrouble?> trouble, {
  required ShadThemeData theme,
}) =>
    runApp(StartupScreen(trouble: trouble, theme: theme));

class StartupScreen extends StatelessWidget {
  const StartupScreen({super.key, required this.trouble, required this.theme});

  final ValueListenable<StartupTrouble?> trouble;
  final ShadThemeData theme;

  @override
  Widget build(BuildContext context) {
    return DefaultAssetBundle(
      bundle: appAssets,
      child: ShadApp(
        locale: resolveAppLocale(
          picked: null,
          system: WidgetsBinding.instance.platformDispatcher.locales,
        ),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        themeMode: ThemeMode.dark,
        darkTheme: theme,
        builder: (context, child) => ShadButtonWrapper(
          wrap: pressScaleButton,
          child: child ?? const SizedBox.shrink(),
        ),
        home: ValueListenableBuilder(
          valueListenable: trouble,
          builder: (context, trouble, _) => switch (trouble) {
            null => const SizedBox.shrink(),
            StartupFailed(storageRefused: true) => const StoreWaitFace(
                (wait: StoreWait.noRoomInThisBrowser, retrying: false),
                onTryAgain: reloadBrowserPage,
              ),
            _ => _Page(trouble: trouble),
          },
        ),
      ),
    );
  }
}

class _Page extends StatelessWidget {
  const _Page({required this.trouble});

  final StartupTrouble trouble;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final l10n = context.l10n;
    final (title, body, detail) = switch (trouble) {
      StartupStillGoing(:final step) => (
          l10n.startupStillGoingTitle,
          l10n.startupStillGoingBody,
          l10n.startupStillGoingDetail(step),
        ),
      StartupFailed(:final error) => (
          l10n.startupFailedTitle,
          l10n.startupFailedBody,
          l10n.startupFailedDetail('$error'.split('\n').first),
        ),
    };
    return ColoredBox(
      color: theme.colorScheme.background,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasCustomWindowChrome) const _Strip(),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.h4.copyWith(
                          fontSize: 20,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        body,
                        style: theme.textTheme.p.copyWith(
                          fontSize: 14,
                          color: theme.colorScheme.mutedForeground,
                        ),
                      ),
                      const SizedBox(height: 12),
                      SelectableText(
                        detail,
                        style: theme.textTheme.small.copyWith(
                          fontSize: 12,
                          color: theme.colorScheme.mutedForeground,
                        ),
                      ),
                      const SizedBox(height: 24),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _CopyReportButton(primary: trouble is StartupFailed),
                          ShadButton.outline(
                            onPressed: _quit,
                            child: Text(l10n.startupClose),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Strip extends StatelessWidget {
  const _Strip();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: kWindowStripHeight,
      decoration: BoxDecoration(
        color: Settings.tacticalVioletTheme.card,
        border: Border(
          bottom: BorderSide(color: Settings.tacticalVioletTheme.border),
        ),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MacTrafficLightInset(),
          Expanded(
            child: WindowDragArea(child: Row(children: [IcarusWordmark()])),
          ),
          WindowCaptionButtons(),
        ],
      ),
    );
  }
}

class _CopyReportButton extends StatefulWidget {
  const _CopyReportButton({required this.primary});

  final bool primary;

  @override
  State<_CopyReportButton> createState() => _CopyReportButtonState();
}

enum _Copy { ready, copied, failed }

class _CopyReportButtonState extends State<_CopyReportButton> {
  var _copy = _Copy.ready;
  Timer? _settle;

  @override
  void dispose() {
    _settle?.cancel();
    super.dispose();
  }

  Future<void> _copyReport() async {
    final result = await _putReportOnClipboard();
    if (!mounted) return;
    setState(() => _copy = result);
    _settle?.cancel();
    _settle = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copy = _Copy.ready);
    });
  }

  Future<_Copy> _putReportOnClipboard() async {
    final report = AppErrorReporter.buildClipboardReport(
      appProviderContainer.read(inAppDebugProvider),
    );
    try {
      await Clipboard.setData(ClipboardData(text: report));
      return _Copy.copied;
    } on PlatformException catch (error) {
      AppErrorReporter.reportWarning(
        'The startup report could not be copied',
        source: 'startup',
        error: error,
      );
      return _Copy.failed;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final label = Text(switch (_copy) {
      _Copy.ready => l10n.startupCopyReport,
      _Copy.copied => l10n.startupReportCopied,
      _Copy.failed => l10n.startupReportNotCopied,
    });
    return widget.primary
        ? ShadButton(onPressed: _copyReport, child: label)
        : ShadButton.outline(onPressed: _copyReport, child: label);
  }
}

void _quit() => unawaited(
      defaultTargetPlatform == TargetPlatform.macOS
          ? windowManager.destroy()
          : windowManager.close(),
    );
