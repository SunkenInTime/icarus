import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/convex_strategy_repository.dart'
    show isShareLinkRevokedError;
import 'package:icarus/const/custom_icons.dart';
import 'package:icarus/const/form_factor.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/routes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/interactive_map.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/widgets/store_sync_words.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart';
import 'package:icarus/providers/agent_filter_provider.dart';
import 'package:icarus/providers/collab/unshown_cloud_content_provider.dart';
import 'package:toastification/toastification.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/delete_menu_provider.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/share_link_provider.dart';
import 'package:icarus/providers/strategy_opening_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/local_draft.dart';
import 'package:icarus/widgets/dialogs/recover_draft_dialog.dart';
import 'package:icarus/strategy/local_open_failed.dart';
import 'package:icarus/widgets/editor_pictures.dart';
import 'package:icarus/services/open_cloud_strategy_store.dart';
import 'package:icarus/services/unsaved_strategy_guard.dart';
import 'package:icarus/sidebar.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/widgets/canvas_paste.dart';
import 'package:icarus/widgets/delete_capture.dart';
import 'package:icarus/widgets/dot_matrix_loaders.dart';
import 'package:icarus/widgets/strategy_access_watcher.dart';
import 'package:icarus/widgets/strategy_view_skeleton.dart';
import 'package:icarus/widgets/strategy_edit_boundary.dart';
import 'package:icarus/widgets/strategy_quick_switcher.dart';
import 'package:icarus/widgets/touch_strategy_viewer.dart';
import 'package:icarus/widgets/touch/strategy_editor.dart';
import 'package:icarus/widgets/map_selector.dart';
import 'package:icarus/widgets/pages_bar.dart';
import 'package:icarus/widgets/store_page_loading.dart';
import 'package:icarus/widgets/editor_toolbar.dart';
import 'package:icarus/collab/community_models.dart';
import 'package:icarus/widgets/community/community_post_view.dart';
import 'package:icarus/widgets/community/community_review.dart';
import 'package:flutter/services.dart';
import 'package:icarus/widgets/strategy_presence.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'package:url_launcher/url_launcher.dart';
import 'package:icarus/widgets/window_chrome.dart';
import 'package:icarus/strategy/open_seen.dart';
import 'package:meta/meta.dart';
import 'package:icarus/widgets/editor_operation_scope.dart';
import 'package:icarus/widgets/eased_route_transition.dart';
import 'package:icarus/widgets/editor_input_gate.dart';

class StrategyView extends ConsumerStatefulWidget {
  const StrategyView({
    super.key,
    this.initialStrategyId,
    this.initialStrategyName,
    this.initialStrategySource = StrategySource.local,
    this.initialMapValue,
    this.initialIsAttack = true,
    this.initialPageId,
    this.backTooltip,
    this.communityPost,
    this.startExpanded = false,
    required this.asked,
  });

  final OpenSeen asked;

  final String? initialStrategyId;
  final String? initialStrategyName;
  final StrategySource initialStrategySource;
  final MapValue? initialMapValue;
  final bool initialIsAttack;

  /// The page to open on; the first when null.
  final String? initialPageId;

  /// Set when the editor was opened from somewhere other than the library
  /// (a replay's Capture): leaving goes back there, so the leading button is
  /// a back arrow with this tooltip instead of the house.
  final String? backTooltip;

  /// Set when the strategy is a Community post, read through its token
  /// (see showCommunityPost): the editor shows the post's controls instead
  /// of an editor's, first as a quick look over the Community tab.
  final CommunityPost? communityPost;

  /// Opens [communityPost] at full screen instead of as a quick look.
  final bool startExpanded;

  /// A Community post over the tab it was opened from: a sheet first, that
  /// opens out to the full view-only editor in place.
  @useResult
  static EditorPush openPost(
    NavigatorState navigator,
    CommunityPost post, {
    required OpenSeen asked,
    bool expanded = false,
  }) {
    final claimed = _claim(navigator, asked);
    if (claimed == null) return const Refused();
    return Pushed(navigator
        .push(_communityRoute(post, asked: claimed, expanded: expanded)));
  }

  @useResult
  static EditorPush open(
    NavigatorState navigator, {
    required OpenSeen asked,
    String? initialStrategyId,
    String? initialStrategyName,
    StrategySource initialStrategySource = StrategySource.local,
    MapValue? initialMapValue,
    bool initialIsAttack = true,
    String? initialPageId,
    String? backTooltip,
  }) {
    final claimed = _claim(navigator, asked);
    if (claimed == null) return const Refused();
    return Pushed(navigator.push(_route(
      asked: claimed,
      initialStrategyId: initialStrategyId,
      initialStrategyName: initialStrategyName,
      initialStrategySource: initialStrategySource,
      initialMapValue: initialMapValue,
      initialIsAttack: initialIsAttack,
      initialPageId: initialPageId,
      backTooltip: backTooltip,
    )));
  }

  static final onScreen = ValueNotifier<int>(0);

  static OpenSeen? _claim(NavigatorState navigator, OpenSeen asked) =>
      ProviderScope.containerOf(navigator.context)
          .read(strategyProvider.notifier)
          .claimForAnEditor(asked);

  static EditorClaim? claimOf(Route<dynamic> editor) =>
      switch (editor.settings.arguments) {
        final EditorClaim claim => claim,
        _ => null,
      };

  @useResult
  static OpenSeen? claimInPlace(
    Route<dynamic> editor,
    StrategyProvider strategies,
    OpenSeen asked,
  ) {
    final claim = claimOf(editor);
    if (claim == null || !claim.takesAnOpenInPlace) return null;
    final claimed = strategies.claimForAnEditor(asked);
    if (claimed != null) claim._by = claimed;
    return claimed;
  }

  static PageRoute<void> _communityRoute(
    CommunityPost post, {
    required OpenSeen asked,
    bool expanded = false,
  }) {
    return PageRouteBuilder<void>(
      settings: RouteSettings(
        name: Routes.strategyView,
        arguments: EditorClaim.post(asked),
      ),
      opaque: false,
      barrierColor: const Color(0x99000000),
      transitionDuration: const Duration(milliseconds: 200),
      reverseTransitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (context, animation, _) => StrategyView(
        initialStrategyId: post.strategyPublicId,
        initialStrategyName: post.title,
        initialStrategySource: StrategySource.cloud,
        initialMapValue: post.map,
        initialIsAttack: post.side != CommunitySide.defense,
        communityPost: post,
        startExpanded: expanded,
        asked: asked,
      ),
      transitionsBuilder: (context, animation, _, child) =>
          EasedRouteTransition(
        animation: animation,
        scaleFrom: 0.98,
        leavesAsLastSeen: true,
        child: child,
      ),
    );
  }

  static PageRoute<void> _route({
    required OpenSeen asked,
    String? initialStrategyId,
    String? initialStrategyName,
    StrategySource initialStrategySource = StrategySource.local,
    MapValue? initialMapValue,
    bool initialIsAttack = true,
    String? initialPageId,
    String? backTooltip,
  }) {
    return PageRouteBuilder<void>(
      settings: RouteSettings(
        name: Routes.strategyView,
        arguments: initialStrategyId == null
            ? EditorClaim.showing(asked)
            : EditorClaim.opening(asked),
      ),
      transitionDuration: const Duration(milliseconds: 200),
      reverseTransitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (context, animation, _) => StrategyView(
        initialStrategyId: initialStrategyId,
        initialStrategyName: initialStrategyName,
        initialStrategySource: initialStrategySource,
        initialMapValue: initialMapValue,
        initialIsAttack: initialIsAttack,
        initialPageId: initialPageId,
        backTooltip: backTooltip,
        asked: asked,
      ),
      transitionsBuilder: (context, animation, _, child) =>
          EasedRouteTransition(
        animation: animation,
        scaleFrom: 0.96,
        leavesAsLastSeen: true,
        child: child,
      ),
    );
  }

  /// The editor for the named route [Routes.strategyView], which is what a
  /// web page reload inside the editor restarts on. The route name carries no
  /// strategy, so this reopens the cloud strategy the tab last had open
  /// ([openCloudStrategyId]). With nothing to reopen it returns an empty
  /// editor only when [opensEmpty]; otherwise (the web beta) it returns null, and the navigator falls back to the library.
  static PageRoute<void>? restoredRoute({
    required String? openCloudStrategyId,
    required bool opensEmpty,
    required OpenSeen asked,
  }) {
    if (openCloudStrategyId != null) {
      return _route(
        asked: asked,
        initialStrategyId: openCloudStrategyId,
        initialStrategySource: StrategySource.cloud,
      );
    }
    return opensEmpty ? _route(asked: asked) : null;
  }

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _StrategyViewState();
}

final class EditorClaim {
  EditorClaim.opening(this._by)
      : isPost = false,
        _shown = false;
  EditorClaim.showing(this._by)
      : isPost = false,
        _shown = true;
  EditorClaim.post(this._by)
      : isPost = true,
        _shown = false;

  OpenSeen _by;
  final bool isPost;
  bool _shown;

  bool get takesAnOpenInPlace => _shown && !isPost;

  bool isHeldBy(OpenSeen asked) => identical(_by, asked);
}

class _StrategyViewState extends ConsumerState<StrategyView> {
  late bool _expanded = widget.startExpanded;
  ToastificationItem? _unshownItemsNotice;
  ToastificationItem? _unshownSettingsNotice;

  /// Keeps the map's canvas mounted when a quick look opens out.
  final _communityCanvasKey = GlobalKey(debugLabel: 'community-canvas');

  /// Set when the reader leaves for the library. The editor stays mounted
  /// while it animates out, so being mounted does not mean still wanted.
  bool _hasLeft = false;

  late bool _picturesDecoded = !kIsWeb || widget.initialStrategyId == null;

  /// How the initial load waits. A reader who left meanwhile gets nothing
  /// more from it: the load ends at that wait. test/open_attempt_test.dart
  /// fails on an `await` in the load that does not go through here.
  Future<T> _unlessLeft<T>(Future<T> step) async {
    final result = await step;
    if (_hasLeft || !mounted) throw const _LeftWhileLoading();
    return result;
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialStrategyId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_picturesDecoded) unawaited(_waitForPictures());
        unawaited(_loadInitialStrategy());
      });
    }
    StrategyView.onScreen.value++;
  }

  Future<void> _waitForPictures() async {
    await EditorPictures.decode(context)
        .timeout(EditorPictures.longestWait, onTimeout: () {});
    if (mounted) setState(() => _picturesDecoded = true);
  }

  @override
  void dispose() {
    StrategyView.onScreen.value--;
    super.dispose();
  }

  Future<void> _loadInitialStrategy() async {
    final strategyId = widget.initialStrategyId;
    final source = widget.initialStrategySource;
    if (strategyId == null) return;
    final claim = _claim;
    final strategies = ref.read(strategyProvider.notifier);
    if (!widget.asked.isNow(strategies.askedByTheUserNow())) {
      _leaveAfterFailedLoad();
      return;
    }

    var notRead = false;
    try {
      final LocalOpenChange opened;
      switch (source) {
        case StrategySource.local:
          opened = await _unlessLeft(
            strategies.openLocal(
              strategyId,
              pageId: widget.initialPageId,
              asked: widget.asked,
              whenShown: () => claim?._shown = true,
            ),
          );
        case StrategySource.cloud:
          final viewingThroughLink =
              ref.read(shareLinkViewProvider)?.strategyPublicId == strategyId;
          if (!viewingThroughLink &&
              !await _unlessLeft(_waitForCloudWorkspace())) {
            // Signed out, or the cloud is unreachable: nothing failed to
            // load, and the library says which, so go back without an error.
            _leaveAfterFailedLoad();
            return;
          }
          opened = await _unlessLeft(
            strategies.openCloud(
              strategyId,
              pageId: widget.initialPageId,
              asked: widget.asked,
              whenShown: () => claim?._shown = true,
            ),
          );
      }
      switch (opened) {
        case Changed():
          break;
        case GaveWay():
          _leaveAfterFailedLoad();
        case Missing():
          notRead = true;
          throw StateError('Strategy "$strategyId" was not found.');
      }
    } on _LeftWhileLoading {
      // The home button works from the first frame; the load went with the
      // editor.
    } catch (error, stackTrace) {
      developer.log(
        'Error loading strategy: $error',
        name: 'strategy_view',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted || !_ownsItsRoute) return;
      // Refused: the access-lost dialog says so over the skeleton, and
      // leads out (see StrategyAccessWatcher).
      if (ref.read(strategyAccessLostProvider)) return;
      final notKept = source == StrategySource.cloud &&
          ref.read(remoteEditorSnapshotProvider).error
              is StrategyNotKeptOffline;
      final stoppedHere = source == StrategySource.cloud
          ? stoppedHereWords(
              context.l10n,
              ref.read(storeAccountWorkProvider),
              strategyId,
              canDuplicate: ref.read(openedMayDuplicateProvider(strategyId)),
            )
          : null;
      final strategies = ref.read(strategyProvider.notifier);
      switch (strategies.closeAfterFailedOpen(asked: widget.asked)) {
        case Changed():
          break;
        case GaveWay() when !widget.asked.isNow(strategies.askedByTheUserNow()):
          _leaveAfterFailedLoad();
          return;
        case GaveWay():
          break;
      }
      Settings.showToast(
        message: stoppedHere != null
            ? stoppedHere
            : notKept
                ? context.l10n.syncStatusStrategyNeedsConnection
                : notRead && source == StrategySource.local
                    ? localOpenFailedMessage(context.l10n, ref, strategyId)
                    : context.l10n.strategyViewLoadFailed,
        backgroundColor: notKept
            ? Settings.tacticalVioletTheme.secondary
            : Settings.tacticalVioletTheme.destructive,
      );
      _leaveAfterFailedLoad();
    }
  }

  EditorClaim? get _claim => switch (ModalRoute.of(context)) {
        final route? => StrategyView.claimOf(route),
        null => null,
      };

  bool get _ownsItsRoute =>
      mounted && !_hasLeft && (_claim?.isHeldBy(widget.asked) ?? true);

  bool _showsItsOpenLoading(StrategyOpening? opening, OpenSeen now) {
    if (widget.initialStrategyId == null) return false;
    return switch (now.opens - widget.asked.opens) {
      0 => true,
      1 => opening != null || now.strategyId != widget.initialStrategyId,
      _ => false,
    };
  }

  /// Takes this editor off the screen after its strategy failed to open.
  /// Another screen may have been pushed over it meanwhile (a share link
  /// opening its own editor), and a plain pop would close that one and
  /// leave this one behind it, showing its loading screen for good.
  Future<void> _askAboutFoundDraft(String strategyId) async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || ref.read(draftFoundProvider) != strategyId) return;
    final answer = await askAboutFoundDraft(context);
    if (!mounted || ref.read(draftFoundProvider) != strategyId) return;
    if (answer == FoundDraftAnswer.later) return _leaveToLibrary();
    final done = answer == FoundDraftAnswer.recover
        ? await recoverFoundDraft(ref.read)
        : await discardFoundDraft(ref.read);
    if (done || !mounted) return;
    Settings.showToast(
      message: context.l10n.saveButtonFailed,
      backgroundColor: Settings.tacticalVioletTheme.destructive,
    );
    unawaited(_askAboutFoundDraft(strategyId));
  }

  void _leaveAfterFailedLoad() {
    if (!_ownsItsRoute) return;
    final route = ModalRoute.of(context);
    if (route == null || route.isCurrent) {
      Navigator.maybePop(context);
    } else if (route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  /// Resolves [cloudWorkspaceOutcomeProvider] once it settles. After a page
  /// reload the editor can open before sign-in is restored, so a cloud
  /// strategy waits here rather than failing on an unready backend.
  Future<bool> _waitForCloudWorkspace() {
    final settled = Completer<bool>();
    final subscription = ref.listenManual<bool?>(
      cloudWorkspaceOutcomeProvider,
      (_, outcome) {
        if (outcome != null && !settled.isCompleted) settled.complete(outcome);
      },
      fireImmediately: true,
    );
    return settled.future.whenComplete(subscription.close);
  }

  /// Leaves the post for the reader's copy of it, [strategyPublicId].
  Future<void> _openCommunityCopy(String strategyPublicId) async {
    // Read before leaving: this view is gone once it has.
    final open = ref.read(sharedStrategyToOpenProvider.notifier);
    await _leaveToLibrary();
    if (_hasLeft) open.state = strategyPublicId;
  }

  Future<void> _leaveToLibrary() async {
    final answer = await guardUnsavedStrategyExit(
      context: context,
      ref: ref,
      source: 'StrategyView.leaveToLibrary',
    );
    if (!mounted) return;
    if (answer case Leave(:final seen)) {
      switch (ref.read(strategyProvider.notifier).closeStrategy(asked: seen)) {
        case Changed():
          ref
              .read(interactionStateProvider.notifier)
              .update(InteractionState.navigation);
          ref
              .read(agentFilterProvider.notifier)
              .updateFilterState(FilterState.all);
          ref.read(deleteMenuProvider.notifier).requestClose();
          _hasLeft = true;
          if (mounted) Navigator.pop(context);
          forgetCommunityPost(ref, widget.communityPost?.strategyPublicId);
        case GaveWay():
          break;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(openCloudStrategyRecorderProvider);
    // A reader who is here only through a share link loses the strategy the
    // moment its owner disables the link.
    ref.listen(draftFoundProvider, (_, found) {
      if (found != null) unawaited(_askAboutFoundDraft(found));
    });
    ref.listen(remoteEditorSnapshotProvider, (_, next) {
      final error = next.error;
      if (error == null ||
          !isShareLinkRevokedError(error) ||
          ref.read(shareLinkViewProvider) == null) {
        return;
      }
      ref.read(shareLinkControllerProvider.notifier).forgetViewedLink();
      Settings.showToast(
        message: widget.communityPost != null
            ? context.l10n.communityPostTakenDown
            : context.l10n.strategyViewShareLinkDisabled,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
      unawaited(_leaveToLibrary());
    });
    ref.listen(unshownCloudContentProvider, (previous, next) {
      final shownBefore = {
        for (final element in previous?.elements ?? const []) element.publicId,
      };
      final newElements = next.elements
          .any((element) => !shownBefore.contains(element.publicId));
      final newSettings = next.settings != null && previous?.settings == null;
      ToastificationItem? notify(ToastificationItem? replaced, String message) {
        if (replaced != null) Settings.dismissToast(replaced);
        return Settings.showToast(
          message: message,
          backgroundColor: Settings.tacticalVioletTheme.secondary,
          autoCloseDuration: const Duration(seconds: 8),
        );
      }

      if (newElements) {
        _unshownItemsNotice = notify(
          _unshownItemsNotice,
          context.l10n.strategyMsgPageHasUnshownItems(next.elements.length),
        );
      }
      if (newSettings) {
        _unshownSettingsNotice = notify(
          _unshownSettingsNotice,
          context.l10n.strategyMsgPageHasUnshownSettings,
        );
      }
    });
    ref.watch(
      strategyProvider.select((state) => (state.strategyId, state.source)),
    );
    ref.watch(openCountProvider);
    final viewOnly = ref.watch(isViewOnlyStrategyProvider);
    final showSkeleton = !_picturesDecoded ||
        _showsItsOpenLoading(
          ref.watch(strategyOpeningProvider),
          ref.read(strategyProvider.notifier).askedByTheUserNow(),
        );

    final formFactor = FormFactor.of(context);
    final touch = formFactor.isTouch;

    if (widget.communityPost case final post?) {
      return StrategyAccessWatcher(
        onLeave: _leaveToLibrary,
        child: _buildCommunityPost(context, post, loading: showSkeleton),
      );
    }

    if (showSkeleton) {
      // Watched from the first frame: opening can be refused outright.
      return StrategyAccessWatcher(
        onLeave: _leaveToLibrary,
        child: Scaffold(
          // The skeleton is the desktop editor's shape, panels and all.
          // The way back to the library works from the first frame: a load
          // that never finishes must not hold the reader here.
          body: touch
              ? Stack(
                  children: [
                    const Center(child: IcarusMarkLoader(columns: 18)),
                    SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: _LeaveButton(
                          onPressed: _leaveToLibrary,
                          backTooltip: widget.backTooltip,
                        ),
                      ),
                    ),
                  ],
                )
              : StrategyViewSkeleton(
                  strategyName: widget.initialStrategyName,
                  mapValue: widget.initialMapValue,
                  isAttack: widget.initialIsAttack,
                  leading: _LeaveButton(
                    onPressed: _leaveToLibrary,
                    backTooltip: widget.backTooltip,
                  ),
                ),
        ),
      );
    }

    if (viewOnly && touch) {
      return StrategyAccessWatcher(
        onLeave: _leaveToLibrary,
        child: TouchStrategyViewer(
          onLeave: _leaveToLibrary,
          backTooltip: widget.backTooltip,
        ),
      );
    }

    if (formFactor == FormFactor.phone) {
      return StrategyAccessWatcher(
        onLeave: _leaveToLibrary,
        child: TouchStrategyEditor(
          onLeave: _leaveToLibrary,
          backTooltip: widget.backTooltip,
        ),
      );
    }

    final editor = Scaffold(
      body: Column(
        children: [
          // The same 40px strip as the library, so the traffic lights never
          // move: Library and the wordmark on the left, the strategy in the
          // middle, Discord on the right. The map card lives on the canvas
          // with the toolbar.
          AppWindowStrip(
            child: Stack(
              children: [
                Row(
                  children: [
                    const SizedBox(width: 6),
                    _LeaveButton(
                      onPressed: _leaveToLibrary,
                      backTooltip: widget.backTooltip,
                    ),
                    const IcarusWordmark(),
                    const Expanded(
                      child: WindowDragArea(child: SizedBox.expand()),
                    ),
                    // Who else has this strategy open. Beside the strategy's
                    // own name, where you look to see what you're in.
                    const StrategyPresenceAvatars(),
                    const _DiscordLink(),
                    const SizedBox(width: 10),
                  ],
                ),
                const Center(child: StrategyQuickSwitcher()),
              ],
            ),
          ),
          // The canvas runs right up to the strip; each floating panel keeps
          // its own 8px of air so no bare band shows between the two.
          Expanded(
            child: EditorInputGate(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Positioned.fill(
                    child: StrategyEditBoundary(child: DeleteCapture()),
                  ),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: RepaintBoundary(child: InteractiveMap()),
                  ),
                  const Positioned.fill(child: StorePageLoading()),
                  const Align(
                    alignment: Alignment.topLeft,
                    child: Padding(
                      padding: EdgeInsets.all(8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CanvasChrome(
                            child: StrategyEditBoundary(
                              disabledOpacity: 0.55,
                              child: MapSelector(),
                            ),
                          ),
                          SizedBox(height: 8),
                          EditorToolbar(),
                        ],
                      ),
                    ),
                  ),
                  const Align(
                    alignment: Alignment.bottomLeft,
                    child: Padding(
                      padding: EdgeInsets.all(8.0),
                      child: CanvasChrome(child: PagesBar()),
                    ),
                  ),
                  // Tools and agents only place things; a view-only reader
                  // gets the map in their place.
                  if (!viewOnly)
                    const Align(
                      alignment: Alignment.centerRight,
                      child: StrategyEditBoundary(
                        disabledOpacity: 0.55,
                        child: SideBarUI(),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    return StrategyAccessWatcher(
      onLeave: _leaveToLibrary,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CanvasPaste(child: editor),
          Positioned.fill(
            child: EditorOpeningSkeleton(
              leading: _LeaveButton(
                onPressed: _leaveToLibrary,
                backTooltip: widget.backTooltip,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// A Community post: a sheet over the tab (the quick look) that opens out
  /// to the full view-only editor, the map staying where it is.
  Widget _buildCommunityPost(
    BuildContext context,
    CommunityPost post, {
    required bool loading,
  }) {
    const theme = Settings.tacticalVioletTheme;
    final l10n = context.l10n;
    final expanded = _expanded;
    final underReview = ref.watch(communityPostUnderReviewProvider);
    final width = MediaQuery.sizeOf(context).width;
    final side = width > 1000 ? 62.0 : 16.0;
    final canvas = KeyedSubtree(
      key: _communityCanvasKey,
      child: loading
          ? const Center(child: IcarusMarkLoader(columns: 18))
          : Stack(
              clipBehavior: Clip.none,
              children: [
                const Align(
                  alignment: Alignment.centerLeft,
                  child: RepaintBoundary(
                      child: InteractiveMap(dotsBeyondMap: true)),
                ),
                Align(
                  alignment: Alignment.topLeft,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Says which map and side; a reader can't change it.
                        const CanvasChrome(
                          child: IgnorePointer(child: MapSelector()),
                        ),
                        if (expanded) ...[
                          const SizedBox(height: 8),
                          const EditorToolbar(),
                        ],
                      ],
                    ),
                  ),
                ),
                if (!expanded)
                  Align(
                    alignment: Alignment.topCenter,
                    // Centred between the map card and the window buttons,
                    // and cut short before it reaches either; a narrow sheet
                    // still leaves the title room for its name.
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final inset = ((constraints.maxWidth - 180) / 2)
                            .clamp(0.0, 276.0);
                        return Padding(
                          padding: EdgeInsets.fromLTRB(inset, 12, inset, 0),
                          child: CommunityPostTitle(post: post, height: 38),
                        );
                      },
                    ),
                  ),
                if (!expanded)
                  Align(
                    alignment: Alignment.topRight,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CommunityWindowButton(
                            icon: LucideIcons.maximize2,
                            tooltip: l10n.communityOpenFullScreen,
                            onPressed: () => setState(() => _expanded = true),
                          ),
                          const SizedBox(width: 8),
                          CommunityWindowButton(
                            icon: LucideIcons.x,
                            tooltip: l10n.communityClose,
                            onPressed: _leaveToLibrary,
                          ),
                        ],
                      ),
                    ),
                  ),
                Align(
                  alignment: Alignment.bottomLeft,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: expanded
                        ? const CanvasChrome(child: PagesBar())
                        : const CommunityPageStepper(),
                  ),
                ),
                if (underReview)
                  Align(
                    alignment: Alignment.topRight,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: CommunityReportsCard(post: post),
                    ),
                  ),
                Align(
                  alignment: Alignment.bottomRight,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: underReview
                        ? CommunityReviewActions(
                            post: post,
                            onDecided: _leaveToLibrary,
                          )
                        : CommunityPostActions(
                            post: post,
                            onOpenCopy: _openCommunityCopy,
                          ),
                  ),
                ),
              ],
            ),
    );
    final frame = Column(
      children: [
        if (expanded)
          AppWindowStrip(
            child: Stack(
              children: [
                Row(
                  children: [
                    const SizedBox(width: 6),
                    _LeaveButton(onPressed: _leaveToLibrary),
                    const IcarusWordmark(),
                    const Expanded(
                      child: WindowDragArea(child: SizedBox.expand()),
                    ),
                    const _DiscordLink(),
                    const SizedBox(width: 10),
                  ],
                ),
                Center(
                  child: CommunityPostTitle(
                    post: post,
                    hidden:
                        underReview && !ref.watch(communityPostStillUpProvider),
                  ),
                ),
              ],
            ),
          ),
        Expanded(child: canvas),
      ],
    );
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (!_expanded) unawaited(_leaveToLibrary());
          },
          // The quick look's pages; the full view has the editor's own keys.
          if (!_expanded) ...{
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                unawaited(stepCommunityPage(ref, -1)),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                unawaited(stepCommunityPage(ref, 1)),
          },
        },
        child: Focus(
          autofocus: true,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (!expanded)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _leaveToLibrary,
                ),
              AnimatedPadding(
                duration: const Duration(milliseconds: 220),
                curve: Settings.easeOut,
                padding: expanded
                    ? EdgeInsets.zero
                    : EdgeInsets.fromLTRB(side, 56, side, 54),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Settings.easeOut,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: theme.background,
                    borderRadius: BorderRadius.circular(expanded ? 0 : 16),
                    border: Border.all(
                      color: expanded ? Colors.transparent : theme.border,
                    ),
                  ),
                  child: frame,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Ends the editor's initial load once the reader has left it.
class _LeftWhileLoading implements Exception {
  const _LeftWhileLoading();
}

/// The editor's way out, at the left of the window strip: the house back to
/// the library, or a back arrow when [backTooltip] names somewhere else.
class _LeaveButton extends StatelessWidget {
  const _LeaveButton({required this.onPressed, this.backTooltip});

  final VoidCallback onPressed;
  final String? backTooltip;

  @override
  Widget build(BuildContext context) {
    return ShadTooltip(
      builder: (context) => Text(
        backTooltip ?? context.l10n.strategyViewBackToLibraryTooltip,
      ),
      child: ShadIconButton.ghost(
        key: const ValueKey('editor-back'),
        width: 28,
        height: 28,
        foregroundColor: Settings.tacticalVioletTheme.mutedForeground,
        hoverForegroundColor: Settings.tacticalVioletTheme.foreground,
        onPressed: onPressed,
        icon: Icon(
          backTooltip == null
              ? LucideIcons.house300
              : LucideIcons.chevronLeft300,
          size: 18,
        ),
      ),
    );
  }
}

/// The bug-report link at the end of the editor strip: text when there is
/// room, the glyph alone when there isn't.
class _DiscordLink extends StatelessWidget {
  const _DiscordLink();

  @override
  Widget build(BuildContext context) {
    const theme = Settings.tacticalVioletTheme;
    final showLabel = MediaQuery.sizeOf(context).width >= 1000;
    final button = ShadButton.ghost(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      foregroundColor: theme.mutedForeground,
      hoverForegroundColor: theme.foreground,
      onPressed: () async {
        await launchUrl(Settings.dicordLink);
      },
      leading: showLabel ? null : const Icon(CustomIcons.discord, size: 16),
      child: showLabel
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.l10n.strategyViewDiscordPrompt,
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(width: 8),
                const Icon(CustomIcons.discord, size: 16),
              ],
            )
          : const SizedBox.shrink(),
    );
    if (showLabel) return button;
    return ShadTooltip(
      builder: (context) => Text(context.l10n.strategyViewDiscordPrompt),
      child: button,
    );
  }
}
