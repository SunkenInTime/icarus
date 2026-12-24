import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:icarus/const/settings.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';

class ProgressToastState {
  const ProgressToastState({
    required this.message,
    required this.progress,
    this.count,
    this.isComplete = false,
  });

  final String message;

  final double? progress;

  final String? count;
  final bool isComplete;
}

ToastificationItem showProgressToast(
    ValueListenable<ProgressToastState> state) {
  final toast = toastification.showCustom(
    autoCloseDuration: null,
    alignment: Alignment.bottomCenter,
    builder: (context, holder) {
      return ValueListenableBuilder<ProgressToastState>(
        valueListenable: state,
        builder: (context, toastState, _) {
          final textStyle = ShadTheme.of(context)
              .textTheme
              .small
              .copyWith(color: Colors.white);
          return AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            curve: Settings.easeOut,
            width: 280,
            margin: const EdgeInsets.all(16),
            padding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
            decoration: BoxDecoration(
              color: toastState.isComplete
                  ? Settings.allyBGColor
                  : Settings.tacticalVioletTheme.primary,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: Settings.tacticalVioletTheme.border,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        switchInCurve: Settings.easeOut,
                        switchOutCurve: Settings.easeOut.flipped,
                        layoutBuilder: (current, previous) => Stack(
                          alignment: Alignment.centerLeft,
                          children: [...previous, if (current != null) current],
                        ),
                        child: Text(
                          toastState.message,
                          key: ValueKey<String>(toastState.message),
                          style: textStyle,
                        ),
                      ),
                    ),
                    if (toastState.count case final count?) ...[
                      const SizedBox(width: 12),
                      Text(
                        count,
                        style: textStyle.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: switch (toastState.progress) {
                    null => const _Bar(value: null),
                    final progress => TweenAnimationBuilder<double>(
                        tween: Tween<double>(
                          begin: 0,
                          end: progress.clamp(0, 1),
                        ),
                        duration: const Duration(milliseconds: 350),
                        curve: Settings.easeOut,
                        builder: (context, value, _) => _Bar(value: value),
                      ),
                  },
                ),
              ],
            ),
          );
        },
      );
    },
  );
  WidgetsBinding.instance.scheduleFrame();
  return toast;
}

class _Bar extends StatelessWidget {
  const _Bar({required this.value});

  final double? value;

  @override
  Widget build(BuildContext context) => LinearProgressIndicator(
        value: value,
        minHeight: 4,
        backgroundColor: Colors.white.withValues(alpha: 0.22),
        valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
      );
}
