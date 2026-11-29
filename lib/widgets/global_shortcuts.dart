import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/const/form_factor.dart';
import 'package:icarus/const/shortcut_info.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/agent_filter_provider.dart';
import 'package:icarus/providers/canvas_selection_provider.dart';
import 'package:icarus/providers/caption_card_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/delete_menu_provider.dart';
import 'package:icarus/providers/duplicate_drag_modifier_provider.dart';
import 'package:icarus/providers/hovered_delete_target_provider.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/snap_to_map_key_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/pen_provider.dart';
import 'package:icarus/providers/placement_center_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/text_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/widgets/delete_helpers.dart';
import 'package:icarus/widgets/rotate_helpers.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/widgets/platform_feature_toast.dart';
import 'package:uuid/uuid.dart';
import 'package:icarus/widgets/new_page_copy_toast.dart';
import 'package:icarus/providers/strategy_opening_provider.dart';

class GlobalShortcuts extends ConsumerStatefulWidget {
  const GlobalShortcuts({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<GlobalShortcuts> createState() => _GlobalShortcutsState();
}

class _GlobalShortcutsState extends ConsumerState<GlobalShortcuts>
    with WidgetsBindingObserver {
  bool _handleModifierKeyEvent(KeyEvent event) {
    ref.read(duplicateDragModifierProvider.notifier).handleKeyEvent(event);
    ref.read(snapToMapKeyProvider.notifier).handleKeyEvent(event);
    // Alt on its own takes a browser to its menu, and the next key with it.
    // Claimed here so the page keeps it. Alt with another key still reaches
    // the browser: that key is a separate event.
    return kIsWeb && SnapToMapKeyNotifier.isAlt(event.logicalKey);
  }

  // Catches shortcuts for the whole app; it is never a Tab stop. Skipping
  // traversal also keeps it out of Flutter's reading-order sort: on web that
  // sort runs when the page first takes focus, before the first layout, and
  // measuring this node beside the navigator threw "RenderBox was not laid
  // out" on every load (flutter/flutter#191508).
  final FocusNode _focusNode = FocusNode(
    debugLabel: 'global-shortcuts',
    skipTraversal: true,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_handleModifierKeyEvent);
  }

  late final _shortcuts = _ClosedWhileOpening(
    () => ref.read(strategyOpeningProvider) != null,
  );

  @override
  void dispose() {
    _shortcuts.dispose();
    HardwareKeyboard.instance.removeHandler(_handleModifierKeyEvent);
    WidgetsBinding.instance.removeObserver(this);
    _focusNode.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      ref.read(duplicateDragModifierProvider.notifier).clear();
      ref.read(snapToMapKeyProvider.notifier).clear();
    }
  }

  // A held button means a drag or a rotation handle is mid-edit; the widget
  // commits its own angle on release, which would overwrite a keyed turn.
  int _pointersDown = 0;

  void _dismissDeleteMenu() {
    ref.read(deleteMenuProvider.notifier).requestClose();
  }

  @override
  Widget build(BuildContext context) {
    final capabilities = ref.watch(currentStrategyCapabilitiesProvider);
    // Nobody should delete what they can't see, with a keyboard attached to
    // a phone and the editor under the turn-your-phone notice.
    final editorCovered =
        FormFactor.of(context).coversEditor(MediaQuery.sizeOf(context)) &&
            ref.watch(strategyProvider.select((value) => value.isOpen)) &&
            !ref.watch(isViewOnlyStrategyProvider);

    // The focus node sits inside Shortcuts, so shortcuts still fire when
    // the node itself holds focus. With the web semantics tree on, a click
    // on an empty part of the page focuses it.
    final writingCaption = ref.watch(writingCaptionProvider);
    _shortcuts.shortcuts = editorCovered || writingCaption
        ? const {}
        : ShortcutInfo.globalShortcutsFor(
            ref.watch(appPreferencesProvider).customShortcutBindings,
          );
    return Shortcuts.manager(
      manager: _shortcuts,
      child: Actions(
        actions: {
          NavigationActionIntent: CallbackAction<NavigationActionIntent>(
            onInvoke: (intent) {
              _dismissDeleteMenu();
              ref
                  .read(interactionStateProvider.notifier)
                  .update(InteractionState.navigation);
              return null;
            },
          ),
          ToggleAgentFilterIntent: CallbackAction<ToggleAgentFilterIntent>(
            onInvoke: (intent) {
              _dismissDeleteMenu();
              ref.read(agentFilterProvider.notifier).toggleAllOnMap();
              return null;
            },
          ),
          ForwardPageIntent: CallbackAction<ForwardPageIntent>(
            onInvoke: (intent) async {
              _dismissDeleteMenu();
              await ref.read(strategyProvider.notifier).forwardPage();
              return null;
            },
          ),
          BackwardPageIntent: CallbackAction<BackwardPageIntent>(
            onInvoke: (intent) async {
              _dismissDeleteMenu();
              await ref.read(strategyProvider.notifier).backwardPage();
              return null;
            },
          ),
          SwitchSideIntent: CallbackAction<SwitchSideIntent>(
            onInvoke: (intent) async {
              if (!capabilities.canChangeEveryPage) return null;
              _dismissDeleteMenu();
              await ref
                  .read(strategyProvider.notifier)
                  .switchSide(allPages: true);
              return null;
            },
          ),
          SwitchSideThisPageIntent: CallbackAction<SwitchSideThisPageIntent>(
            onInvoke: (intent) async {
              _dismissDeleteMenu();
              await ref
                  .read(strategyProvider.notifier)
                  .switchSide(allPages: false);
              return null;
            },
          ),
          AddPageIntent: CallbackAction<AddPageIntent>(
            onInvoke: (intent) async {
              if (!capabilities.canAddPage) return null;
              _dismissDeleteMenu();
              showNewPageGaps(
                ref.read(l10nProvider),
                await ref.read(strategyProvider.notifier).addPage(),
              );
              return null;
            },
          ),
          ToggleLineupIntent: CallbackAction<ToggleLineupIntent>(
            onInvoke: (intent) {
              if (!capabilities.canEditPages) return null;
              if (!ensureFeatureAvailable(ref, PlatformFeature.addLineups)) {
                return null;
              }
              _dismissDeleteMenu();
              if (ref.read(interactionStateProvider) ==
                  InteractionState.lineUpPlacing) {
                ref
                    .read(interactionStateProvider.notifier)
                    .update(InteractionState.navigation);
              } else {
                ref
                    .read(interactionStateProvider.notifier)
                    .update(InteractionState.lineUpPlacing);
              }
              return null;
            },
          ),
          OpenInAppDebugIntent: CallbackAction<OpenInAppDebugIntent>(
            onInvoke: (intent) async {
              _dismissDeleteMenu();
              await AppErrorReporter.openDebugLog();
              return null;
            },
          ),
          ContextualDeleteIntent: CallbackAction<ContextualDeleteIntent>(
            onInvoke: (intent) {
              if (!capabilities.canEditPages) return null;
              // What the user selected goes before what the cursor is on.
              if (ref.read(canvasSelectionProvider).isNotEmpty) {
                _dismissDeleteMenu();
                ref.read(canvasSelectionProvider.notifier).deleteSelected();
                return null;
              }
              final hoveredTarget = ref.read(hoveredDeleteTargetProvider);
              if (hoveredTarget != null) {
                _dismissDeleteMenu();
                ref.read(hoveredDeleteTargetProvider.notifier).state = null;
                deleteHoveredTarget(ref, hoveredTarget);
                return null;
              }

              final deleteMenuState = ref.read(deleteMenuProvider);
              if (deleteMenuState.isOpenRequested) {
                _dismissDeleteMenu();
                return null;
              }

              ref.read(deleteMenuProvider.notifier).requestOpen(
                    reason: DeleteMenuOpenReason.keyboard,
                  );
              return null;
            },
          ),
          RotateHoveredIntent: CallbackAction<RotateHoveredIntent>(
            onInvoke: (intent) {
              if (!capabilities.canEditPages || _pointersDown > 0) return null;
              final hoveredTarget = ref.read(hoveredDeleteTargetProvider);
              if (hoveredTarget == null) return null;
              rotateHoveredTarget(
                ref,
                hoveredTarget,
                clockwise: intent.clockwise,
              );
              return null;
            },
          ),
          UndoActionIntent: CallbackAction<UndoActionIntent>(
            onInvoke: (intent) {
              if (!capabilities.canEditPages) return null;
              _dismissDeleteMenu();
              ref.read(actionProvider.notifier).undoAction();
              return null;
            },
          ),
          AddedTextIntent: CallbackAction<AddedTextIntent>(
            onInvoke: (intent) {
              if (!capabilities.canEditPages) return null;
              _dismissDeleteMenu();
              const uuid = Uuid();
              final placementCenter = ref.read(placementCenterProvider);
              const defaultTextWidth = 185.0;
              const defaultTextHeight = 40.0;
              final centeredTopLeft = placementCenter -
                  const Offset(defaultTextWidth / 2, defaultTextHeight / 2);

              ref.read(textProvider.notifier).addText(
                    PlacedText(
                      position: centeredTopLeft,
                      id: uuid.v4(),
                      size: defaultTextWidth,
                      fontSize: 16,
                      sizeVersion: worldSizedMediaVersion,
                    ),
                  );
              return null;
            },
          ),
          ToggleDrawingIntent: CallbackAction<ToggleDrawingIntent>(
            onInvoke: (intent) {
              if (!capabilities.canEditPages) return null;
              _dismissDeleteMenu();
              if (ref.read(interactionStateProvider) ==
                  InteractionState.drawing) {
                ref
                    .read(interactionStateProvider.notifier)
                    .update(InteractionState.navigation);
              } else {
                ref
                    .read(interactionStateProvider.notifier)
                    .update(InteractionState.drawing);
              }
              return null;
            },
          ),
          ToggleErasingIntent: CallbackAction<ToggleErasingIntent>(
            onInvoke: (intent) async {
              if (!capabilities.canEditPages) return null;
              _dismissDeleteMenu();
              if (ref.read(interactionStateProvider) ==
                  InteractionState.erasing) {
                ref
                    .read(interactionStateProvider.notifier)
                    .update(InteractionState.navigation);
              } else {
                ref
                    .read(interactionStateProvider.notifier)
                    .update(InteractionState.erasing);
                await ref.read(penProvider.notifier).buildCursors();
              }
              return null;
            },
          ),
          RedoActionIntent: CallbackAction<RedoActionIntent>(
            onInvoke: (intent) {
              if (!capabilities.canEditPages) return null;
              _dismissDeleteMenu();
              ref.read(actionProvider.notifier).redoAction();
              return null;
            },
          ),
          SaveStrategyIntent: CallbackAction<SaveStrategyIntent>(
            onInvoke: (intent) async {
              if (!capabilities.canEditPages) return null;
              _dismissDeleteMenu();
              final strategyId = ref.read(strategyProvider).strategyId;
              if (strategyId == null) return null;
              final l10n = context.l10n;
              try {
                await ref.read(strategyProvider.notifier).forceSaveNow(
                      strategyId,
                    );
                if (!mounted) return null;
                Settings.showToast(
                  message: l10n.globalShortcutsFileSaved,
                  backgroundColor: Colors.green,
                );
              } catch (_) {
                if (!mounted) return null;
                Settings.showToast(
                  message: l10n.globalShortcutsSaveFailed,
                  backgroundColor: Colors.red,
                );
              }
              return null;
            },
          ),
        },
        child: Focus(
          focusNode: _focusNode,
          autofocus: true,
          child: Listener(
            onPointerDown: (_) => _pointersDown++,
            onPointerUp: (_) => _pointersDown--,
            onPointerCancel: (_) => _pointersDown--,
            // A two-finger trackpad drag can hold a handle too.
            onPointerPanZoomStart: (_) => _pointersDown++,
            onPointerPanZoomEnd: (_) => _pointersDown--,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

final class _ClosedWhileOpening extends ShortcutManager {
  _ClosedWhileOpening(this._opening);

  final bool Function() _opening;

  @override
  KeyEventResult handleKeypress(BuildContext context, KeyEvent event) =>
      _opening()
          ? KeyEventResult.ignored
          : super.handleKeypress(context, event);
}
