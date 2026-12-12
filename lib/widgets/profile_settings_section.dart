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
    return SettingsScopeCard(
      title: context.l10n.settingsProfile,
      child: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: AnimatedSwitcher(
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
        ),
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
    return _IdentityCard(
      avatar: Icon(
        LucideIcons.user,
        size: 24,
        color: Settings.tacticalVioletTheme.mutedForeground,
      ),
      name: l10n.settingsAccountNotSignedIn,
      detail: l10n.settingsAccountSignedOutDescription,
      action: ShadButton(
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
    final name = authState.displayName(l10n);
    final email = authState.user?.email;
    final needsNewerIcarus = ref.watch(clientUpgradeRequiredProvider);

    final (String status, IconData statusIcon, Color statusColor) =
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
                    Settings.settingsPersistenceAccent,
                  ),
                ConvexAuthStatus.configuring => (
                    l10n.settingsSyncConnecting,
                    LucideIcons.refreshCw,
                    Settings.settingsNeutralAccent,
                  ),
                ConvexAuthStatus.offline => (
                    l10n.settingsSyncOffline,
                    LucideIcons.cloudOff,
                    Settings.settingsNeutralAccent,
                  ),
                ConvexAuthStatus.incident => (
                    l10n.settingsSyncNeedsAttention,
                    LucideIcons.circleAlert,
                    theme.destructive,
                  ),
                ConvexAuthStatus.signedOut => (
                    l10n.settingsSyncInactive,
                    LucideIcons.cloudOff,
                    Settings.settingsNeutralAccent,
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

    final signInMethod = authState.signInMethod;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _IdentityCard(
          avatar: Text(
            name.characters.first.toUpperCase(),
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w500,
              color: theme.foreground,
            ),
          ),
          avatarUrl: authState.avatarUrl,
          name: name,
          detail: email != null && email != name ? email : null,
          action: ShadButton.outline(
            key: const ValueKey('settings-sign-out'),
            size: ShadButtonSize.sm,
            onPressed: authState.isLoading
                ? null
                : () async {
                    await ref.read(guardedSignOutRequestProvider)(context);
                  },
            child: Text(l10n.commonSignOut),
          ),
        ),
        const SizedBox(height: 8),
        _ProfileTile(
          icon: statusIcon,
          iconColor: statusColor,
          title: l10n.settingsProfileCloudSync,
          description: status,
          trailing: syncAction,
        ),
        if (signInMethod != null)
          _ProfileTile(
            icon: LucideIcons.keyRound,
            iconColor: switch (signInMethod) {
              SignInMethod.discord => Settings.settingsDiscordAccent,
              SignInMethod.email => Settings.settingsNeutralAccent,
            },
            title: l10n.settingsProfileSignIn,
            description: switch (signInMethod) {
              SignInMethod.discord => l10n.settingsProfileSignInDiscord,
              SignInMethod.email => l10n.settingsProfileSignInEmail,
            },
          ),
      ],
    );
  }
}

class _IdentityCard extends StatelessWidget {
  const _IdentityCard({
    required this.avatar,
    required this.name,
    required this.action,
    this.avatarUrl,
    this.detail,
  });

  final Widget avatar;
  final String? avatarUrl;
  final String name;
  final String? detail;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;
    final textTheme = ShadTheme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.secondary.withValues(alpha: 0.45),
        border: Border.all(color: theme.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            AccountAvatar(
              radius: 28,
              backgroundColor: theme.muted,
              avatarUrl: avatarUrl,
              fallback: avatar,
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
                  if (detail case final detail?) ...[
                    const SizedBox(height: 2),
                    Text(
                      detail,
                      maxLines: 2,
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
            action,
          ],
        ),
      ),
    );
  }
}

class _ProfileTile extends StatelessWidget {
  const _ProfileTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.description,
    this.trailing,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String description;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            height: 24,
            child: Icon(icon, size: 20, color: iconColor),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title),
                const SizedBox(height: 2),
                Text(
                  description,
                  style: ShadTheme.of(context).textTheme.small.copyWith(
                        color: Settings.tacticalVioletTheme.mutedForeground,
                        fontSize: 12,
                        height: 1.35,
                      ),
                ),
              ],
            ),
          ),
          if (trailing case final trailing?) ...[
            const SizedBox(width: 12),
            trailing,
          ],
        ],
      ),
    );
  }
}
