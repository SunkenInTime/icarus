import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/folder_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/share_link_provider.dart';
import 'package:icarus/share/current_share_origin.dart';
import 'package:icarus/share/share_link_copy.dart';
import 'package:icarus/share/share_link_format.dart';
import 'package:icarus/widgets/account_avatar.dart';
import 'package:icarus/widgets/dialogs/confirm_alert_dialog.dart';
import 'package:icarus/widgets/text_editing_shortcut_scope.dart';
import 'package:icarus/services/product_metrics.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:icarus/widgets/loading_spinner.dart';

/// Headline like: Share "My Strategy Name" (`"` in [name] become `'`).
String _shareDialogHeadline(AppLocalizations l10n, String name) {
  final safe = name.replaceAll('"', "'");
  return l10n.shareLinksTitle(safe);
}

const _stateSwitchDuration = Duration(milliseconds: 180);
const _hoverDuration = Duration(milliseconds: 120);
const _copiedFlashDuration = Duration(milliseconds: 1200);

String _relativeTime(AppLocalizations l10n, DateTime time) {
  final diff = DateTime.now().difference(time);
  if (diff.inMinutes < 1) return l10n.shareLinksJustNow;
  if (diff.inHours < 1) return l10n.shareLinksMinutesAgo(diff.inMinutes);
  if (diff.inDays < 1) return l10n.shareLinksHoursAgo(diff.inHours);
  if (diff.inDays < 30) return l10n.shareLinksDaysAgo(diff.inDays);
  return '${time.year}-${time.month.toString().padLeft(2, '0')}'
      '-${time.day.toString().padLeft(2, '0')}';
}

String _memberName(AppLocalizations l10n, ShareMember member) =>
    member.displayName ?? l10n.shareLinksTeammateFallback;

/// The owner's own name as teammates see it: an email sign-in shows the
/// part before the @, as the server stores it.
String _ownerName(String displayName) {
  final at = displayName.indexOf('@');
  return at > 0 ? displayName.substring(0, at) : displayName;
}

/// The owner's view of who can open a strategy or folder and the links that
/// let people in. People come first: what the owner usually checks is who
/// is in, and the links are how more people get there.
class ShareLinksDialog extends ConsumerStatefulWidget {
  const ShareLinksDialog({
    super.key,
    required this.targetType,
    required this.targetPublicId,
    required this.title,
  });

  final String targetType;
  final String targetPublicId;
  final String title;

  @override
  ConsumerState<ShareLinksDialog> createState() => _ShareLinksDialogState();
}

Future<void> showAddSharedItemDialog(BuildContext context) {
  return showShadDialog<void>(
    context: context,
    builder: (_) => const AddSharedItemDialog(),
  );
}

enum _LoadStatus { loading, error, ready }

class _ShareLinksDialogState extends ConsumerState<ShareLinksDialog> {
  List<ShareLinkSummary> _links = const [];
  List<ShareMember> _members = const [];

  /// Where the next page of people starts; null once all are here.
  String? _nextCursor;
  bool _loadingMore = false;

  /// Moves on whenever the people are read again from the first page, so a
  /// page asked for before then is dropped instead of appended.
  int _peopleGeneration = 0;

  /// Links whose joiners the server is still removing, a batch at a time.
  final Set<String> _removingFrom = {};

  /// Shared folders the target sits in: their people can open it too.
  List<String> _sharedFolders = const [];

  /// Who each link let in, by token.
  Map<String, ShareLinkJoins> _joins = const {};

  /// Whether the people could not be read. The links still work then, so
  /// the dialog keeps them and offers a retry for the people alone.
  bool _membersFailed = false;

  /// Bumped for a person each time their role is changed, so their switch
  /// rebuilds from what the server then holds: a ShadSelect keeps a pick
  /// the server refused otherwise. Only theirs: rebuilding another
  /// person's switch would close its menu mid-use.
  final Map<String, int> _roleRevisions = {};
  _LoadStatus _status = _LoadStatus.loading;
  bool _isCreating = false;
  String? _disablingToken;
  final Set<String> _busyMemberIds = {};
  String _selectedRole = 'viewer';

  int get _activeLinkCount => _links.where((link) => !link.isRevoked).length;

  ConvexStrategyRepository get _repository =>
      ref.read(convexStrategyRepositoryProvider);

  Future<void> _load({bool showLoading = true}) async {
    final generation = ++_peopleGeneration;
    if (showLoading) {
      setState(() => _status = _LoadStatus.loading);
    }
    final target = (
      targetType: widget.targetType,
      targetPublicId: widget.targetPublicId,
    );
    final links = _repository.listShareLinks(
      targetType: target.targetType,
      targetPublicId: target.targetPublicId,
    );
    // The people, folders and counts need the newer server; without them
    // the links still work.
    ({
      ShareMemberPage page,
      List<String> folders,
      Map<String, ShareLinkJoins> joins,
    })? people;
    try {
      final results = await Future.wait([
        _repository.listShareMembers(
          targetType: target.targetType,
          targetPublicId: target.targetPublicId,
        ),
        _repository.listShareFolderAccess(
          targetType: target.targetType,
          targetPublicId: target.targetPublicId,
        ),
        _repository.listShareLinkJoins(
          targetType: target.targetType,
          targetPublicId: target.targetPublicId,
        ),
      ]);
      people = (
        page: results[0] as ShareMemberPage,
        folders: results[1] as List<String>,
        joins: results[2] as Map<String, ShareLinkJoins>,
      );
    } catch (_) {
      people = null;
    }
    try {
      final loadedLinks = await links;
      // A later read has started; it brings fresher people and links.
      if (!mounted || generation != _peopleGeneration) return;
      setState(() {
        // Drops any Show more asked for while this read was out.
        _peopleGeneration++;
        _loadingMore = false;
        _links = loadedLinks;
        _members = people?.page.members ?? const [];
        _nextCursor = people?.page.nextCursor;
        _sharedFolders = people?.folders ?? const [];
        _joins = people?.joins ?? const {};
        _membersFailed = people == null;
        _status = _LoadStatus.ready;
      });
    } catch (_) {
      if (!mounted || generation != _peopleGeneration) return;
      setState(() => _status = _LoadStatus.error);
    }
  }

  Future<void> _loadMore() async {
    final cursor = _nextCursor;
    if (cursor == null || _loadingMore) return;
    final generation = _peopleGeneration;
    setState(() => _loadingMore = true);
    try {
      final page = await _repository.listShareMembers(
        targetType: widget.targetType,
        targetPublicId: widget.targetPublicId,
        cursor: cursor,
      );
      if (!mounted || generation != _peopleGeneration) return;
      setState(() {
        _members = [..._members, ...page.members];
        _nextCursor = page.nextCursor;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted || generation != _peopleGeneration) return;
      Settings.showToast(
        message: context.l10n.shareLinksLoadMoreFailed,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
      // The cursor itself may be what the server refused; start over.
      await _load(showLoading: false);
    }
  }

  /// The server removes a link's joiners a batch at a time, some of them
  /// after disabling returns. Waits until the link's count reaches zero, or
  /// two minutes pass, showing "Removing people…" meanwhile; then reads the
  /// people again.
  Future<void> _followRemoval(String token) async {
    final deadline = DateTime.now().add(const Duration(minutes: 2));
    while (DateTime.now().isBefore(deadline)) {
      try {
        final joins = await _repository.listShareLinkJoins(
          targetType: widget.targetType,
          targetPublicId: widget.targetPublicId,
        );
        if ((joins[token]?.joined ?? 0) == 0) break;
      } catch (_) {
      }
      if (!mounted) return;
      setState(() => _removingFrom.add(token));
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!mounted) return;
    }
    if (!mounted) return;
    setState(() => _removingFrom.remove(token));
    await _load(showLoading: false);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _createLink() async {
    final l10n = context.l10n;
    setState(() => _isCreating = true);
    final token = generateIcarusShareCode();
    try {
      await _repository.createShareLink(
        targetType: widget.targetType,
        targetPublicId: widget.targetPublicId,
        token: token,
        role: _selectedRole,
      );
      ProductMetrics.instance
          .shareLinkCreated(role: _selectedRole, target: widget.targetType);
      await Clipboard.setData(ClipboardData(
          text: buildIcarusShareLink(token, origin: currentShareOrigin())));
      Settings.showToast(
        message: l10n.shareLinksLinkCopied,
        backgroundColor: Settings.tacticalVioletTheme.primary,
      );
      await _load(showLoading: false);
    } catch (_) {
      Settings.showToast(
        message: l10n.shareLinksCreateFailed,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
    } finally {
      if (mounted) {
        setState(() => _isCreating = false);
      }
    }
  }

  Future<void> _disableLink(String token) async {
    final joins = _joins[token] ?? ShareLinkJoins.none;
    final removeMembers = await showShadDialog<bool>(
      context: context,
      builder: (_) => _DisableLinkDialog(joins: joins),
    );
    if (removeMembers == null || !mounted) return;
    final l10n = ref.read(l10nProvider);
    setState(() => _disablingToken = token);
    var disabled = false;
    try {
      await _repository.revokeShareLink(
        targetType: widget.targetType,
        targetPublicId: widget.targetPublicId,
        token: token,
        removeMembers: removeMembers,
      );
      disabled = true;
    } catch (_) {
      Settings.showToast(
        message: ShareLinkCopy.disableFailure(l10n),
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
    }
    if (!mounted) return;
    // Reload either way: a disable whose answer was lost may still have
    // happened, and the dialog shows what the server holds.
    await _load(showLoading: false);
    if (!mounted) return;
    setState(() => _disablingToken = null);
    if (disabled && removeMembers) unawaited(_followRemoval(token));
  }

  Future<void> _setRole(ShareMember member, String role) async {
    if (role == member.role) return;
    final l10n = ref.read(l10nProvider);
    setState(() => _busyMemberIds.add(member.memberId));
    try {
      await _repository.setShareMemberRole(
        targetType: widget.targetType,
        targetPublicId: widget.targetPublicId,
        memberId: member.memberId,
        role: role,
      );
      ProductMetrics.instance.shareMembership('role_changed');
    } catch (_) {
      Settings.showToast(
        message: ShareLinkCopy.roleChangeFailure(l10n),
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
    }
    // Reload either way, so the switch shows what the server holds.
    _roleRevisions.update(member.memberId, (n) => n + 1, ifAbsent: () => 1);
    await _load(showLoading: false);
    if (mounted) {
      setState(() => _busyMemberIds.remove(member.memberId));
    }
  }

  Future<void> _remove(ShareMember member) async {
    final confirmed = await ConfirmAlertDialog.show(
      context: context,
      title: ShareLinkCopy.removeMemberTitle(
        context.l10n,
        _memberName(context.l10n, member),
      ),
      content: ShareLinkCopy.removeMemberDescription(context.l10n),
      confirmText: ShareLinkCopy.removeMemberAction(context.l10n),
      isDestructive: true,
    );
    if (!confirmed || !mounted) return;
    final l10n = ref.read(l10nProvider);
    setState(() => _busyMemberIds.add(member.memberId));
    try {
      await _repository.removeShareMember(
        targetType: widget.targetType,
        targetPublicId: widget.targetPublicId,
        memberId: member.memberId,
      );
      ProductMetrics.instance.shareMembership('removed');
      await _load(showLoading: false);
    } catch (_) {
      Settings.showToast(
        message: ShareLinkCopy.removeMemberFailure(l10n),
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
    } finally {
      if (mounted) {
        setState(() => _busyMemberIds.remove(member.memberId));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final maxBodyHeight = MediaQuery.sizeOf(context).height - 280;
    final l10n = context.l10n;

    return ShadDialog(
      title: Text(
        _shareDialogHeadline(l10n, widget.title),
        softWrap: true,
      ),
      description: Text(
        ShareLinkCopy.dialogDescription(
          context.l10n,
          widget.targetType,
          // Links made on web point at the web app (see currentShareOrigin).
          opensInBrowser: kIsWeb,
        ),
      ),
      actions: [
        ShadButton.secondary(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonDone),
        ),
      ],
      child: SizedBox(
        width: double.infinity,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: maxBodyHeight < 240 ? 240 : maxBodyHeight,
          ),
          child: SingleChildScrollView(
            child: AnimatedSize(
              duration: _stateSwitchDuration,
              curve: Settings.easeOut,
              alignment: Alignment.topCenter,
              child: AnimatedSwitcher(
                duration: _stateSwitchDuration,
                switchInCurve: Settings.easeOut,
                switchOutCurve: Settings.easeOut.flipped,
                child: _buildBody(theme),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(ShadThemeData theme) {
    switch (_status) {
      case _LoadStatus.loading:
        return const _LinkListPlaceholder(key: ValueKey('loading'));
      case _LoadStatus.error:
        return _LinkListMessage(
          key: const ValueKey('error'),
          icon: LucideIcons.circleAlert,
          message: context.l10n.shareLinksLoadFailed,
          action: ShadButton.ghost(
            size: ShadButtonSize.sm,
            onPressed: _load,
            leading: const Icon(LucideIcons.refreshCw, size: 14),
            child: Text(context.l10n.commonRetry),
          ),
        );
      case _LoadStatus.ready:
        return Column(
          key: const ValueKey('ready'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildPeople(),
            const SizedBox(height: 16),
            Container(height: 1, color: theme.colorScheme.border),
            const SizedBox(height: 16),
            _buildNewLink(theme),
            const SizedBox(height: 20),
            _buildLinks(),
          ],
        );
    }
  }

  Widget _buildPeople() {
    final auth = ref.watch(authProvider);
    final theme = ShadTheme.of(context);
    final l10n = context.l10n;
    return Column(
      key: const ValueKey('share-people'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionLabel(
          label: l10n.shareLinksPeopleWithAccess,
          // Counted only once everyone is here.
          count: _membersFailed || _nextCursor != null
              ? null
              : _members.length + 1,
        ),
        const SizedBox(height: 6),
        _PersonRow(
          name: _ownerName(auth.displayName(context.l10n)),
          isYou: true,
          avatarUrl: auth.avatarUrl,
          subtitle: null,
          trailing: const _OwnerLabel(),
        ),
        if (_membersFailed)
          _LinkListMessage(
            key: const ValueKey('share-people-error'),
            icon: LucideIcons.circleAlert,
            message: l10n.shareLinksLoadPeopleFailed,
            action: ShadButton.ghost(
              size: ShadButtonSize.sm,
              onPressed: () => _load(showLoading: false),
              leading: const Icon(LucideIcons.refreshCw, size: 14),
              child: Text(l10n.commonRetry),
            ),
          ),
        for (final member in _members)
          _PersonRow(
            key: ValueKey('share-member-${member.memberId}'),
            name: _memberName(l10n, member),
            avatarUrl: member.avatarUrl,
            subtitle: _joinedSubtitle(l10n, member),
            trailing: _MemberControls(
              member: member,
              revision: _roleRevisions[member.memberId] ?? 0,
              busy: _busyMemberIds.contains(member.memberId),
              onRoleChanged: (role) => _setRole(member, role),
              onRemove: () => _remove(member),
            ),
          ),
        if (_nextCursor != null)
          Align(
            alignment: Alignment.centerLeft,
            child: ShadButton.ghost(
              key: const ValueKey('share-people-more'),
              size: ShadButtonSize.sm,
              onPressed: _loadingMore ? null : _loadMore,
              child: Text(_loadingMore
                  ? l10n.shareLinksLoadingMore
                  : l10n.shareLinksShowMore),
            ),
          ),
        // A folder's people are managed from the folder; here they are one
        // line, however many there are.
        for (final folder in _sharedFolders)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Icon(
                  LucideIcons.folder,
                  size: 14,
                  color: theme.colorScheme.mutedForeground,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.shareLinksFolderAccess(folder),
                    style: theme.textTheme.small.copyWith(
                      color: theme.colorScheme.mutedForeground,
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  String _joinedSubtitle(AppLocalizations l10n, ShareMember member) {
    final when = _relativeTime(l10n, member.joinedAt);
    final token = member.shareLinkToken;
    if (token == null) {
      return l10n.shareLinksJoined(when);
    }
    final link = _links.where((link) => link.token == token).firstOrNull;
    return switch (link?.role) {
      'editor' => l10n.shareLinksJoinedThroughEditLink(when),
      'viewer' => l10n.shareLinksJoinedThroughViewLink(when),
      _ => l10n.shareLinksJoinedThroughLink(when),
    };
  }

  Widget _buildNewLink(ShadThemeData theme) {
    final l10n = context.l10n;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionLabel(label: l10n.shareLinksNewLink),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ShadSelect<String>(
                key: const ValueKey('share-link-role-select'),
                initialValue: _selectedRole,
                selectedOptionBuilder: (context, value) => Text(
                  value == 'editor'
                      ? l10n.shareLinksCanEdit
                      : l10n.shareLinksViewOnly,
                ),
                options: [
                  ShadOption(
                    value: 'viewer',
                    child: _RoleOptionLabel(
                      label: l10n.shareLinksViewOnly,
                      description: l10n.shareLinksViewOnlyLinkDescription,
                    ),
                  ),
                  ShadOption(
                    value: 'editor',
                    child: _RoleOptionLabel(
                      label: l10n.shareLinksCanEdit,
                      description: l10n.shareLinksCanEditLinkDescription,
                    ),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _selectedRole = value);
                  }
                },
              ),
            ),
            const SizedBox(width: 8),
            ShadButton(
              key: const ValueKey('share-link-create-and-copy'),
              onPressed: _isCreating ? null : _createLink,
              leading: _isCreating
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: LoadingSpinner(
                        strokeWidth: 2,
                        color: theme.colorScheme.primaryForeground,
                      ),
                    )
                  : const Icon(LucideIcons.link, size: 16),
              child: Text(_isCreating
                  ? l10n.shareLinksCreating
                  : l10n.shareLinksCreateAndCopy),
            ),
          ],
        ),
        AnimatedSize(
          duration: _stateSwitchDuration,
          curve: Settings.easeOut,
          alignment: Alignment.topLeft,
          child: _selectedRole == 'editor'
              ? Padding(
                  key: const ValueKey('share-link-edit-warning'),
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(
                          LucideIcons.circleAlert,
                          size: 14,
                          color: theme.colorScheme.mutedForeground,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          ShareLinkCopy.editLinkWarning(context.l10n),
                          style: theme.textTheme.small.copyWith(
                            color: theme.colorScheme.mutedForeground,
                            fontSize: 12,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }

  Widget _buildLinks() {
    final l10n = context.l10n;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionLabel(
          label: l10n.shareLinksActiveLinks,
          count: _activeLinkCount > 0 ? _activeLinkCount : null,
        ),
        const SizedBox(height: 10),
        if (_links.isEmpty)
          _LinkListMessage(
            key: const ValueKey('empty'),
            icon: LucideIcons.link2,
            message: l10n.shareLinksNoLinks,
          )
        else
          for (final (index, link) in _links.indexed) ...[
            if (index > 0) const SizedBox(height: 8),
            _ShareLinkTile(
              link: link,
              joins: _joins[link.token] ?? ShareLinkJoins.none,
              removing: _removingFrom.contains(link.token),
              isDisabling: _disablingToken == link.token,
              onDisable: () => _disableLink(link.token),
            ),
          ],
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.label, this.count});

  final String label;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return Row(
      children: [
        Text(
          label,
          style: theme.textTheme.small.copyWith(
            color: theme.colorScheme.mutedForeground,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.2,
          ),
        ),
        if (count != null) ...[
          const SizedBox(width: 8),
          ShadBadge.secondary(child: Text('$count')),
        ],
      ],
    );
  }
}

class _RoleOptionLabel extends StatelessWidget {
  const _RoleOptionLabel({
    required this.label,
    required this.description,
  });

  final String label;
  final String description;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label),
        const SizedBox(height: 2),
        Text(
          description,
          style: theme.textTheme.small.copyWith(
            color: theme.colorScheme.mutedForeground,
            fontSize: 11,
            fontWeight: FontWeight.w400,
          ),
        ),
      ],
    );
  }
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({
    super.key,
    required this.name,
    required this.avatarUrl,
    required this.subtitle,
    required this.trailing,
    this.isYou = false,
  });

  final String name;
  final String? avatarUrl;
  final String? subtitle;
  final Widget trailing;
  final bool isYou;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final initial = name.isEmpty ? '?' : name.characters.first.toUpperCase();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          AccountAvatar(
            radius: 15,
            backgroundColor: theme.colorScheme.muted,
            avatarUrl: avatarUrl,
            fallback: Text(
              initial,
              style: theme.textTheme.small.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.foreground,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text.rich(
                  TextSpan(
                    text: name,
                    children: [
                      if (isYou)
                        TextSpan(
                          text: context.l10n.shareLinksYouSuffix,
                          style: TextStyle(
                            color: theme.colorScheme.mutedForeground,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                    ],
                  ),
                  style: theme.textTheme.small.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: theme.textTheme.small.copyWith(
                      color: theme.colorScheme.mutedForeground,
                      fontSize: 11,
                      fontWeight: FontWeight.w400,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          trailing,
        ],
      ),
    );
  }
}

class _OwnerLabel extends StatelessWidget {
  const _OwnerLabel();

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return Padding(
      // Lines up with the role switches, which sit left of a 32px X.
      padding: const EdgeInsets.only(right: 40),
      child: Text(
        context.l10n.shareLinksOwner,
        style: theme.textTheme.small.copyWith(
          color: theme.colorScheme.mutedForeground,
          fontWeight: FontWeight.w400,
        ),
      ),
    );
  }
}

class _MemberControls extends StatelessWidget {
  const _MemberControls({
    required this.member,
    required this.revision,
    required this.busy,
    required this.onRoleChanged,
    required this.onRemove,
  });

  final ShareMember member;

  /// How many times this person's role was changed (see _roleRevisions).
  final int revision;
  final bool busy;
  final ValueChanged<String> onRoleChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final l10n = context.l10n;
    final name = _memberName(l10n, member);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ShadSelect<String>(
          // Keyed by the role and its revision, so a reload shows what the
          // server holds, even after a pick it refused.
          key: ValueKey(
            'share-member-role-${member.memberId}-${member.role}-$revision',
          ),
          enabled: !busy,
          initialValue: member.role,
          minWidth: 112,
          selectedOptionBuilder: (context, value) => Text(
            value == 'editor' ? l10n.shareLinksCanEdit : l10n.shareLinksCanView,
          ),
          options: [
            ShadOption(
              value: 'viewer',
              child: _RoleOptionLabel(
                label: l10n.shareLinksCanView,
                description: l10n.shareLinksCanViewMemberDescription,
              ),
            ),
            ShadOption(
              value: 'editor',
              child: _RoleOptionLabel(
                label: l10n.shareLinksCanEdit,
                description: l10n.shareLinksCanEditMemberDescription,
              ),
            ),
          ],
          onChanged: (value) {
            if (value != null) onRoleChanged(value);
          },
        ),
        Semantics(
          label: l10n.shareLinksRemoveMember(name),
          button: true,
          enabled: !busy,
          onTap: busy ? null : onRemove,
          excludeSemantics: true,
          child: Tooltip(
            message: l10n.shareLinksRemoveMember(name),
            child: ShadButton.ghost(
              key: ValueKey('share-member-remove-${member.memberId}'),
              size: ShadButtonSize.sm,
              width: 32,
              padding: EdgeInsets.zero,
              onPressed: busy ? null : onRemove,
              child: busy
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: LoadingSpinner(
                        strokeWidth: 2,
                        color: theme.colorScheme.mutedForeground,
                      ),
                    )
                  : Icon(
                      LucideIcons.x,
                      size: 16,
                      color: theme.colorScheme.mutedForeground,
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Confirms disabling a link. Pops null on cancel, otherwise whether to
/// also remove the people who joined through it.
class _DisableLinkDialog extends StatefulWidget {
  const _DisableLinkDialog({required this.joins});

  final ShareLinkJoins joins;

  @override
  State<_DisableLinkDialog> createState() => _DisableLinkDialogState();
}

class _DisableLinkDialogState extends State<_DisableLinkDialog> {
  bool _removeJoined = true;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final joins = widget.joins;
    final anyone = joins.joined > 0;
    final others = joins.more || joins.joined > joins.names.length;
    return ShadDialog.alert(
      title: Text(ShareLinkCopy.disableTitle(context.l10n)),
      description: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(ShareLinkCopy.disableDescription(context.l10n)),
            if (anyone) ...[
              const SizedBox(height: 14),
              ShadCheckbox(
                key: const ValueKey('share-link-disable-remove-joined'),
                value: _removeJoined,
                onChanged: (value) => setState(() => _removeJoined = value),
                label: Text(
                  ShareLinkCopy.removeJoinedLabel(
                    context.l10n,
                    joins.joined,
                    more: joins.more,
                  ),
                  style: theme.textTheme.small.copyWith(
                    color: theme.colorScheme.foreground,
                  ),
                ),
                sublabel: Text(
                  others
                      ? context.l10n.shareLinksJoinedNamesAndOthers(
                          joins.names
                              .join(context.l10n.shareLinksNameSeparator),
                        )
                      : joins.names.join(context.l10n.shareLinksNameSeparator),
                  style: theme.textTheme.small.copyWith(
                    color: theme.colorScheme.mutedForeground,
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        ShadButton.secondary(
          key: const ValueKey('share-link-disable-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonCancel),
        ),
        ShadButton.destructive(
          key: const ValueKey('share-link-disable-confirm'),
          onPressed: () => Navigator.of(context).pop(anyone && _removeJoined),
          child: Text(ShareLinkCopy.disableAction(context.l10n)),
        ),
      ],
    );
  }
}

class _LinkKindBadge extends StatelessWidget {
  const _LinkKindBadge({required this.role, required this.isRevoked});

  final String role;
  final bool isRevoked;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final Color background;
    final Color foreground;
    final IconData? icon;
    final String label;
    if (isRevoked) {
      background = theme.colorScheme.destructive.withValues(alpha: 0.14);
      foreground = theme.colorScheme.destructive;
      icon = null;
      label = ShareLinkCopy.disabledStatus(context.l10n);
    } else {
      // Neutral for both kinds: violet marks actions, and a badge is not one.
      background = theme.colorScheme.muted;
      foreground = theme.colorScheme.mutedForeground;
      icon = role == 'editor' ? LucideIcons.pencil : LucideIcons.eye;
      label = role == 'editor'
          ? context.l10n.shareLinksEditBadge
          : context.l10n.shareLinksViewBadge;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: foreground),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              color: foreground,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ShareLinkTile extends StatefulWidget {
  const _ShareLinkTile({
    required this.link,
    required this.joins,
    required this.removing,
    required this.isDisabling,
    required this.onDisable,
  });

  final ShareLinkSummary link;
  final ShareLinkJoins joins;

  /// Whether its joiners are still being removed.
  final bool removing;
  final bool isDisabling;
  final VoidCallback onDisable;

  @override
  State<_ShareLinkTile> createState() => _ShareLinkTileState();
}

class _ShareLinkTileState extends State<_ShareLinkTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final link = widget.link;
    final url = buildIcarusShareLink(link.token, origin: currentShareOrigin());
    final joins = widget.joins;
    final l10n = context.l10n;
    final created = _relativeTime(l10n, link.createdAt);
    final createdLine = widget.removing
        ? l10n.shareLinksCreatedRemoving(created)
        : joins.joined == 0
            ? l10n.shareLinksCreated(created)
            : joins.more
                ? l10n.shareLinksCreatedJoinedMore(created, joins.joined)
                : l10n.shareLinksCreatedJoined(created, joins.joined);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: _hoverDuration,
        curve: Settings.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          border: Border.all(
            color: _hovered && !link.isRevoked
                ? theme.colorScheme.ring
                : theme.colorScheme.border,
          ),
          borderRadius: theme.radius,
        ),
        child: AnimatedOpacity(
          duration: _hoverDuration,
          curve: Settings.easeOut,
          opacity: link.isRevoked ? 0.6 : 1,
          child: Row(
            children: [
              _LinkKindBadge(role: link.role, isRevoked: link.isRevoked),
              const SizedBox(width: 10),
              Expanded(
                child: Tooltip(
                  message: url,
                  waitDuration: const Duration(milliseconds: 400),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SelectionArea(
                        child: Text(
                          link.token,
                          style: theme.textTheme.small.copyWith(
                            fontFamily: 'monospace',
                            fontSize: 12,
                            height: 1.3,
                            decoration: link.isRevoked
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        createdLine,
                        style: theme.textTheme.small.copyWith(
                          color: theme.colorScheme.mutedForeground,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _CopyIconButton(
                buttonKey: ValueKey('share-link-copy-link-${link.token}'),
                tooltip: l10n.shareLinksCopyLinkTooltip,
                icon: LucideIcons.link,
                enabled: !link.isRevoked,
                textToCopy: url,
                toastMessage: l10n.shareLinksLinkCopied,
              ),
              _CopyIconButton(
                buttonKey: ValueKey('share-link-copy-code-${link.token}'),
                tooltip: l10n.shareLinksCopyCodeTooltip,
                icon: LucideIcons.hash,
                enabled: !link.isRevoked,
                textToCopy: link.token,
                toastMessage: l10n.shareLinksCodeCopied,
              ),
              Semantics(
                label: link.isRevoked
                    ? ShareLinkCopy.disabledTooltip(l10n)
                    : ShareLinkCopy.disableTooltip(l10n),
                button: true,
                enabled: !link.isRevoked && !widget.isDisabling,
                onTap: link.isRevoked || widget.isDisabling
                    ? null
                    : widget.onDisable,
                excludeSemantics: true,
                child: Tooltip(
                  message: link.isRevoked
                      ? ShareLinkCopy.disabledTooltip(l10n)
                      : ShareLinkCopy.disableTooltip(l10n),
                  child: ShadButton.ghost(
                    key: ValueKey('share-link-disable-${link.token}'),
                    size: ShadButtonSize.sm,
                    onPressed: link.isRevoked || widget.isDisabling
                        ? null
                        : widget.onDisable,
                    child: widget.isDisabling
                        ? SizedBox(
                            width: 14,
                            height: 14,
                            child: LoadingSpinner(
                              strokeWidth: 2,
                              color: theme.colorScheme.mutedForeground,
                            ),
                          )
                        : Icon(
                            LucideIcons.link2Off,
                            size: 16,
                            color: link.isRevoked
                                ? theme.colorScheme.mutedForeground
                                : theme.colorScheme.destructive,
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CopyIconButton extends StatefulWidget {
  const _CopyIconButton({
    required this.buttonKey,
    required this.tooltip,
    required this.icon,
    required this.enabled,
    required this.textToCopy,
    required this.toastMessage,
  });

  final Key buttonKey;
  final String tooltip;
  final IconData icon;
  final bool enabled;
  final String textToCopy;
  final String toastMessage;

  @override
  State<_CopyIconButton> createState() => _CopyIconButtonState();
}

class _CopyIconButtonState extends State<_CopyIconButton> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.textToCopy));
    if (!mounted) return;
    setState(() => _copied = true);
    _resetTimer?.cancel();
    _resetTimer = Timer(_copiedFlashDuration, () {
      if (mounted) {
        setState(() => _copied = false);
      }
    });
    Settings.showToast(
      message: widget.toastMessage,
      backgroundColor: Settings.tacticalVioletTheme.primary,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return Semantics(
      label: widget.tooltip,
      button: true,
      enabled: widget.enabled,
      onTap: widget.enabled ? _copy : null,
      excludeSemantics: true,
      child: Tooltip(
        message: widget.tooltip,
        child: ShadButton.ghost(
          key: widget.buttonKey,
          size: ShadButtonSize.sm,
          onPressed: widget.enabled ? _copy : null,
          child: AnimatedSwitcher(
            duration: _hoverDuration,
            switchInCurve: Settings.easeOut,
            switchOutCurve: Settings.easeOut.flipped,
            transitionBuilder: (child, animation) => ScaleTransition(
              scale: animation,
              child: FadeTransition(opacity: animation, child: child),
            ),
            child: _copied
                ? Icon(
                    LucideIcons.check,
                    key: const ValueKey('check'),
                    size: 16,
                    color: theme.colorScheme.primary,
                  )
                : Icon(
                    widget.icon,
                    key: const ValueKey('idle'),
                    size: 16,
                    color: widget.enabled
                        ? theme.colorScheme.foreground
                        : theme.colorScheme.mutedForeground,
                  ),
          ),
        ),
      ),
    );
  }
}

class _LinkListMessage extends StatelessWidget {
  const _LinkListMessage({
    super.key,
    required this.icon,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20, color: theme.colorScheme.mutedForeground),
          const SizedBox(height: 8),
          Text(
            message,
            style: theme.textTheme.muted,
            textAlign: TextAlign.center,
          ),
          if (action != null) ...[
            const SizedBox(height: 8),
            action!,
          ],
        ],
      ),
    );
  }
}

class _LinkListPlaceholder extends StatefulWidget {
  const _LinkListPlaceholder({super.key});

  @override
  State<_LinkListPlaceholder> createState() => _LinkListPlaceholderState();
}

class _LinkListPlaceholderState extends State<_LinkListPlaceholder>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _controller.stop();
      _controller.value = 1;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return FadeTransition(
      opacity: Tween<double>(begin: 0.45, end: 0.9).animate(
        CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
      ),
      child: Column(
        children: [
          for (var i = 0; i < 2; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            Container(
              height: 54,
              decoration: BoxDecoration(
                color: theme.colorScheme.muted.withValues(alpha: 0.4),
                borderRadius: theme.radius,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class AddSharedItemDialog extends ConsumerStatefulWidget {
  const AddSharedItemDialog({super.key});

  @override
  ConsumerState<AddSharedItemDialog> createState() =>
      _AddSharedItemDialogState();
}

class _AddSharedItemDialogState extends ConsumerState<AddSharedItemDialog> {
  final TextEditingController _controller = TextEditingController();
  bool _isSubmitting = false;
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSubmitting) {
      return;
    }
    final token = extractIcarusShareCode(
      _controller.text,
      currentOrigin: currentShareOrigin(),
    );
    final l10n = context.l10n;
    if (token == null || token.isEmpty) {
      setState(() {
        _errorText = _controller.text.trim().isEmpty
            ? l10n.addSharedItemEmpty
            : l10n.addSharedItemInvalid;
      });
      return;
    }
    setState(() {
      _isSubmitting = true;
      _errorText = null;
    });
    final succeeded =
        await ref.read(shareLinkControllerProvider.notifier).redeemToken(token);
    if (!mounted) return;
    setState(() => _isSubmitting = false);
    if (succeeded) {
      // An added strategy opens on top of this dialog, and a plain pop would
      // close the strategy instead, so close this dialog's own route.
      final route = ModalRoute.of(context);
      if (route == null || route.isCurrent) {
        Navigator.of(context).pop();
      } else if (route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    } else {
      setState(() {
        _errorText = l10n.addSharedItemFailed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final hasError = _errorText != null;
    final l10n = context.l10n;

    return ShadDialog(
      title: Text(l10n.addSharedItemTitle),
      description: Text(
        l10n.addSharedItemDescription,
      ),
      actions: [
        ShadButton.secondary(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        ShadButton(
          onPressed: _isSubmitting ? null : _submit,
          leading: _isSubmitting
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: LoadingSpinner(
                    strokeWidth: 2,
                    color: theme.colorScheme.primaryForeground,
                  ),
                )
              : null,
          child: Text(
              _isSubmitting ? l10n.addSharedItemAdding : l10n.addSharedItemAdd),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextEditingShortcutScope(
            child: ShadInput(
              controller: _controller,
              autofocus: true,
              placeholder: Text(
                l10n.addSharedItemPlaceholder(currentShareOrigin().toString()),
              ),
              onSubmitted: (_) => _submit(),
              onChanged: (_) {
                if (_errorText != null) {
                  setState(() => _errorText = null);
                }
              },
              decoration: hasError
                  ? ShadDecoration(
                      border: ShadBorder.all(
                        color: theme.colorScheme.destructive,
                      ),
                    )
                  : null,
            ),
          ),
          AnimatedSize(
            duration: _stateSwitchDuration,
            curve: Settings.easeOut,
            alignment: Alignment.topLeft,
            child: hasError
                ? Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          LucideIcons.circleAlert,
                          size: 13,
                          color: theme.colorScheme.destructive,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _errorText!,
                            style: theme.textTheme.small.copyWith(
                              color: theme.colorScheme.destructive,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

/// Whether the library is showing the top of Shared, where everything was
/// shared with the user directly and so can be left. Items inside a shared
/// folder come with the folder; leaving the folder is what ends them.
bool isAtSharedRoot(WidgetRef ref) =>
    ref.watch(libraryWorkspaceProvider) == LibraryWorkspace.cloud &&
    ref.watch(cloudLibrarySectionProvider) ==
        CloudLibrarySection.sharedWithMe &&
    ref.watch(folderProvider) == null;

/// Asks, then ends the user's own access to a strategy or folder shared
/// with them. The item leaves Shared on its own: the list is live.
Future<void> leaveSharedItem({
  required BuildContext context,
  required WidgetRef ref,
  required String targetType,
  required String targetPublicId,
  required String name,
}) async {
  final l10n = context.l10n;
  final repository = ref.read(convexStrategyRepositoryProvider);
  final confirmed = await ConfirmAlertDialog.show(
    context: context,
    title: l10n.leaveSharedTitle(name.replaceAll('"', "'")),
    content: l10n.leaveSharedDescription,
    confirmText: l10n.commonLeave,
    isDestructive: true,
  );
  if (!confirmed) return;
  try {
    await repository.leaveShared(
      targetType: targetType,
      targetPublicId: targetPublicId,
    );
    ProductMetrics.instance.shareMembership('left');
  } catch (_) {
    Settings.showToast(
      message: l10n.leaveSharedFailed,
      backgroundColor: Settings.tacticalVioletTheme.destructive,
    );
  }
}
