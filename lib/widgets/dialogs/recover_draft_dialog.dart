import 'package:flutter/widgets.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

enum FoundDraftAnswer { recover, discard, later }

Future<FoundDraftAnswer> askAboutFoundDraft(BuildContext context) async =>
    await showShadDialog<FoundDraftAnswer>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        final l10n = context.l10n;
        void answer(FoundDraftAnswer answer) =>
            Navigator.of(context).pop(answer);
        return ShadDialog.alert(
          title: Text(l10n.draftFoundTitle),
          description: Text(l10n.draftFoundDescription),
          actions: [
            ShadButton.ghost(
              onPressed: () => answer(FoundDraftAnswer.later),
              child: Text(l10n.commonCancel),
            ),
            ShadButton.destructive(
              onPressed: () => answer(FoundDraftAnswer.discard),
              child: Text(l10n.draftFoundDontKeep),
            ),
            ShadButton(
              onPressed: () => answer(FoundDraftAnswer.recover),
              child: Text(l10n.draftFoundKeep),
            ),
          ],
        );
      },
    ) ??
    FoundDraftAnswer.later;
