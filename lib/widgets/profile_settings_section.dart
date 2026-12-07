import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/client_upgrade_required_provider.dart';
import 'package:icarus/providers/sign_in_method.dart';
import 'package:icarus/services/guarded_sign_out.dart';
import 'package:icarus/widgets/account_avatar.dart';
import 'package:icarus/widgets/client_upgrade_button.dart';
import 'package:icarus/widgets/dialogs/auth/auth_dialog.dart';
import 'package:icarus/widgets/settings_scope_card.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

class ProfileSettingsSection extends ConsumerWidget {
  const ProfileSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authProvider);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      switchInCurve: Settings.easeOut,
      switchOutCurve: Settings.easeOut.flipped,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topLeft,
        children: [...previous, if (current != null) current],
      ),
      child: authState.isAuthenticated
          ? _SignedInProfile(
              key: const ValueKey('account-signed-in'),
              authState: authState,
            )
          : _SignedOutProfile(
              key: const ValueKey('account-signed-out'),
              authState: authState,
            ),
    );
  }
}

class _SignedOutProfile extends StatelessWidget {
  const _SignedOutProfile({super.key, required this.authState});

  final AppAuthState authState;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SettingsScopeCard(
      title: l10n.settingsProfile,
      description: l10n.settingsAccountSignedOutDescription,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Icon(
              LucideIcons.cloudOff,
              size: 18,
              color: Settings.tacticalVioletTheme.mutedForeground,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                l10n.settingsAccountNotSignedIn,
                style: TextStyle(
                  color: Settings.tacticalVioletTheme.mutedForeground,
                ),
              ),
            ),
            ShadButton(
              size: ShadButtonSize.sm,
              onPressed: authState.isLoading
                  ? null
                  : () {
                      showDialog<void>(
                        context: context,
                        builder: (_) => const AuthDialog(),
                      );
                    },
              child: Text(l10n.commonLogIn),
            ),
          ],
        ),
      ),
    );
  }
}

class _SignedInProfile extends ConsumerWidget {
  const _SignedInProfile({super.key, required this.authState});

  final AppAuthState authState;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const theme = Settings.tacticalVioletTheme;
    final l10n = context.l10n;
    final textTheme = ShadTheme.of(context).textTheme;
    final name = authState.displayName(l10n);
    final email = authState.user?.email;
    final needsNewerIcarus = ref.watch(clientUpgradeRequiredProvider);

    final (String statusLabel, IconData statusIcon, Color statusColor) =
        needsNewerIcarus
            ? (
                l10n.settingsSyncNeedsNewerIcarus,
                LucideIcons.circleAlert,
                theme.destructive,
              )
            : switch (authState.convexAuthStatus) {
                ConvexAuthStatus.ready => (
                    l10n.settingsSyncActive,
                    LucideIcons.cloudCheck,
                    theme.mutedForeground,
                  ),
                ConvexAuthStatus.configuring => (
                    l10n.settingsSyncConnecting,
                    LucideIcons.refreshCw,
                    theme.mutedForeground,
                  ),
                ConvexAuthStatus.offline => (
                    l10n.settingsSyncOffline,
                    LucideIcons.cloudOff,
                    theme.mutedForeground,
                  ),
                ConvexAuthStatus.incident => (
                    l10n.settingsSyncNeedsAttention,
                    LucideIcons.circleAlert,
                    theme.destructive,
                  ),
                ConvexAuthStatus.signedOut => (
                    l10n.settingsSyncInactive,
                    LucideIcons.cloudOff,
                    theme.mutedForeground,
                  ),
              };

    final Widget? syncAction = needsNewerIcarus
        ? ClientUpgradeNotice(
            buttonSize: ShadButtonSize.sm,
            builder: (context, message, action) =>
                action ?? const SizedBox.shrink(),
          )
        : authState.convexAuthStatus == ConvexAuthStatus.incident
            ? ShadButton(
                size: ShadButtonSize.sm,
                onPressed: () {
                  ref
                      .read(authProvider.notifier)
                      .reinitializeConvexAuth(source: 'settings_account');
                },
                child: Text(l10n.commonReconnect),
              )
            : null;

    final signInMethod = switch (authState.signInMethod) {
      SignInMethod.discord => l10n.settingsProfileSignInDiscord,
      SignInMethod.email => l10n.settingsProfileSignInEmail,
      null => null,
    };

    return SettingsScopeCard(
      title: l10n.settingsProfile,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 16),
          Row(
            children: [
              AccountAvatar(
                radius: 28,
                backgroundColor: theme.muted,
                avatarUrl: authState.avatarUrl,
                fallback: Text(
                  name.characters.first.toUpperCase(),
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w500,
                    color: theme.foreground,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.p.copyWith(
                        color: theme.foreground,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                      ),
                    ),
                    if (email != null && email != name) ...[
                      const SizedBox(height: 2),
                      Text(
                        email,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.p.copyWith(
                          color: theme.mutedForeground,
                          fontSize: 14,
                          fontWeight: FontWeight.w400,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              ShadButton.outline(
                key: const ValueKey('settings-sign-out'),
                size: ShadButtonSize.sm,
                onPressed: authState.isLoading
                    ? null
                    : () async {
                        await ref.read(guardedSignOutRequestProvider)(context);
                      },
                child: Text(l10n.commonSignOut),
              ),
            ],
          ),
          const SizedBox(height: 20),
          const SettingsItemDivider(),
          const SizedBox(height: 12),
          _ProfileRow(
            label: l10n.settingsProfileCloudSync,
            value: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(statusIcon, size: 16, color: statusColor),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    statusLabel,
                    textAlign: TextAlign.end,
                    style: TextStyle(color: statusColor, fontSize: 12),
                  ),
                ),
              ],
            ),
            trailing: syncAction,
          ),
          if (signInMethod != null)
            _ProfileRow(
              label: l10n.settingsProfileSignIn,
              value: Text(
                signInMethod,
                textAlign: TextAlign.end,
                style: textTheme.p.copyWith(
                  color: theme.mutedForeground,
                  fontSize: 14,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
          if (email != null) _PasswordRow(email: email),
        ],
      ),
    );
  }
}

class _PasswordRow extends ConsumerStatefulWidget {
  const _PasswordRow({required this.email});

  final String email;

  @override
  ConsumerState<_PasswordRow> createState() => _PasswordRowState();
}

class _PasswordRowState extends ConsumerState<_PasswordRow> {
  bool _sending = false;

  Future<void> _sendLink() async {
    setState(() => _sending = true);
    final result =
        await ref.read(authProvider.notifier).sendPasswordReset(widget.email);
    if (!mounted) return;
    setState(() => _sending = false);
    Settings.showToast(
      message: result.message,
      backgroundColor: result.sent
          ? Settings.tacticalVioletTheme.primary
          : Settings.tacticalVioletTheme.destructive,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return _ProfileRow(
      label: l10n.settingsProfilePassword,
      description: l10n.settingsProfilePasswordDescription,
      trailing: ShadButton.outline(
        key: const ValueKey('settings-send-password-link'),
        size: ShadButtonSize.sm,
        onPressed: _sending ? null : _sendLink,
        child: Text(l10n.settingsProfileSendPasswordLink),
      ),
    );
  }
}

class _ProfileRow extends StatelessWidget {
  const _ProfileRow({
    required this.label,
    this.description,
    this.value,
    this.trailing,
  });

  final String label;
  final String? description;
  final Widget? value;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final textTheme = ShadTheme.of(context).textTheme;
    final labelText = Text(
      label,
      style: textTheme.p.copyWith(
        color: Settings.tacticalVioletTheme.foreground,
        fontSize: 14,
        fontWeight: FontWeight.w400,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          if (description case final description?)
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  labelText,
                  const SizedBox(height: 2),
                  Text(
                    description,
                    style: textTheme.small.copyWith(
                      color: Settings.tacticalVioletTheme.mutedForeground,
                      fontSize: 12,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            )
          else
            labelText,
          if (value case final value?) ...[
            const SizedBox(width: 16),
            Expanded(
              child: Align(alignment: Alignment.centerRight, child: value),
            ),
          ],
          if (trailing case final trailing?) ...[
            const SizedBox(width: 12),
            trailing,
          ],
        ],
      ),
    );
  }
}
