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
import 'package:icarus/startup/startup_watch.dart';
import 'package:icarus/widgets/press_scale.dart';
import 'package:icarus/widgets/window_chrome.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:window_manager/window_manager.dart';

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
          builder: (context, trouble, _) => trouble == null
              ? const SizedBox.shrink()
              : _Page(trouble: trouble),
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
                      Row(
                        children: [
                          _CopyReportButton(primary: trouble is StartupFailed),
                          const SizedBox(width: 8),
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

class _CopyReportButtonState extends State<_CopyReportButton> {
  bool _copied = false;
  Timer? _settle;

  @override
  void dispose() {
    _settle?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    final report = AppErrorReporter.buildClipboardReport(
      appProviderContainer.read(inAppDebugProvider),
    );
    await Clipboard.setData(ClipboardData(text: report));
    if (!mounted) return;
    setState(() => _copied = true);
    _settle?.cancel();
    _settle = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final label = Text(
      _copied
          ? context.l10n.startupReportCopied
          : context.l10n.startupCopyReport,
    );
    return widget.primary
        ? ShadButton(onPressed: _copy, child: label)
        : ShadButton.outline(onPressed: _copy, child: label);
  }
}

void _quit() => unawaited(
      defaultTargetPlatform == TargetPlatform.macOS
          ? windowManager.destroy()
          : windowManager.close(),
    );
