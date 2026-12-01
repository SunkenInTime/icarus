import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/cloud_sync_error_message.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/strategy_capabilities.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/widgets/custom_text_field.dart';
import 'package:icarus/widgets/edit_refused_words.dart';
import 'package:icarus/widgets/loading_spinner.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

class RenameStrategyDialog extends ConsumerStatefulWidget {
  final String strategyId;
  final String currentName;
  final StrategySource source;

  const RenameStrategyDialog({
    super.key,
    required this.strategyId,
    required this.currentName,
    required this.source,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() =>
      _RenameStrategyDialogState();
}

class _RenameStrategyDialogState extends ConsumerState<RenameStrategyDialog> {
  final TextEditingController _textController = TextEditingController();
  bool _renaming = false;

  @override
  void initState() {
    super.initState();
    _textController.text = widget.currentName;
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<void> _rename(String name) async {
    if (_renaming) return;
    final l10n = ref.read(l10nProvider);
    if (name.isEmpty) {
      _toast(l10n.renameStrategyEmptyName);
      return;
    }
    setState(() => _renaming = true);
    final StrategyRenameAnswer answer;
    try {
      answer = await ref.read(strategyProvider.notifier).renameStrategy(
            widget.strategyId,
            name,
            source: widget.source,
          );
    } catch (error, stackTrace) {
      AppErrorReporter.reportWarning(
        'Strategy rename failed',
        source: 'rename_strategy_dialog.rename',
        error: redactSyncDiagnosticText(error),
        stackTrace: stackTrace,
      );
      if (isTypedConvexForbiddenError(error) ||
          isTypedConvexNotFoundError(error)) {
        _close();
        _toast(l10n.quickSwitcherCannotRename);
      } else {
        _keepOpen();
        _toast(l10n.renameStrategyFailed);
      }
      return;
    }
    switch (answer) {
      case StrategyRenamed():
        _close();
      case StrategyRenameRefused(:final why):
        if (why is EditRefusedWithReason) {
          _close();
        } else {
          _keepOpen();
        }
        _toast(editRefusedWords(l10n, why));
      case StrategyNotRenamed():
        _keepOpen();
        _toast(l10n.renameStrategyFailed);
      case StrategyNotRenamedAndTold():
        _keepOpen();
    }
  }

  void _close() {
    if (mounted) Navigator.of(context).pop(true);
  }

  void _keepOpen() {
    if (mounted) setState(() => _renaming = false);
  }

  void _toast(String message) => Settings.showToast(
        message: message,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ShadDialog(
      title: Text(l10n.renameStrategyTitle),
      actions: [
        ShadButton.secondary(
          onPressed: _renaming ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        ShadButton(
          onPressed: _renaming ? null : () => _rename(_textController.text),
          height: 35,
          leading: _renaming
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: LoadingSpinner(strokeWidth: 2),
                )
              : const Icon(LucideIcons.pencil),
          child: Text(l10n.commonRename),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.all(8.0),
        child: CustomTextField(
          hintText: widget.currentName,
          controller: _textController,
          autofocus: true,
          textAlign: TextAlign.start,
          onSubmitted: _rename,
        ),
      ),
    );
  }
}
