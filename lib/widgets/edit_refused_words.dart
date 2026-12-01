import 'package:icarus/collab/strategy_capabilities.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';

String editRefusedWords(AppLocalizations l10n, EditRefused why) =>
    switch (why) {
      EditRefusedViewOnly() => l10n.editRefusedViewOnly,
      EditRefusedAccessLost() => l10n.editRefusedAccessLost,
      EditRefusedWithoutReason() => l10n.editRefusedWithoutReason,
    };

void tellEditRefused(AppLocalizations l10n, EditGate gate) {
  if (gate case final EditRefused why) {
    Settings.showToast(
      message: editRefusedWords(l10n, why),
      backgroundColor: Settings.tacticalVioletTheme.destructive,
    );
  }
}
