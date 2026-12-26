import 'package:flutter/material.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/widgets/dialogs/auth/auth_dialog.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// The one slot above the My Library root that speaks for the cloud half.
/// Its height doesn't depend on [action], so while the message fits on one
/// line, a load that fails swaps the loading banner for the error one
/// without moving the grid.
class LibraryBanner extends StatelessWidget {
  const LibraryBanner({
    super.key,
    required this.leading,
    required this.message,
    this.action,
  });

  final Widget leading;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
        decoration: BoxDecoration(
          color: Settings.tacticalVioletTheme.card,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Settings.tacticalVioletTheme.border),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 28),
          child: Row(
            children: [
              SizedBox.square(dimension: 16, child: leading),
              const SizedBox(width: 10),
              Expanded(child: Text(message)),
              if (action case final action?) action,
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown to a web visitor with no account once they've made something:
/// clearing the browser's data would take it.
class GuestLibraryBanner extends StatelessWidget {
  const GuestLibraryBanner();

  @override
  Widget build(BuildContext context) {
    return LibraryBanner(
      key: const ValueKey('guest-library-banner'),
      leading: Icon(
        LucideIcons.hardDrive,
        size: 16,
        color: Settings.tacticalVioletTheme.mutedForeground,
      ),
      message: context.l10n.guestLibraryBanner,
      action: ShadButton.ghost(
        key: const ValueKey('guest-library-log-in'),
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        onPressed: () => showDialog<void>(
          context: context,
          builder: (_) => const AuthDialog(),
        ),
        child: Text(context.l10n.commonLogIn),
      ),
    );
  }
}
