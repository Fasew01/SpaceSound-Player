import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show TextField;
import 'package:spacesound/core/router/app_router.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/search/presentation/search_providers.dart';

/// `true` when the keyboard focus is inside a text input.
///
/// Shortcuts for Space, arrows and letters must not fire while the user types
/// a search query or edits a setting.
bool isTextInputFocused() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  if (context.widget is EditableText) return true;
  var editing = false;
  context.visitAncestorElements((element) {
    final widget = element.widget;
    if (widget is EditableText || widget is TextField) {
      editing = true;
      return false;
    }
    return true;
  });
  return editing;
}

/// Root keyboard handler for playback hotkeys and Windows media keys.
///
/// The handler checks physical keys first, so the shortcuts work with the
/// Russian keyboard layout too (`Ь`, `Д`, `В` on the same keys as M, L, D).
class PlaybackShortcutLayer extends ConsumerStatefulWidget {
  /// Creates the layer around the app content.
  const PlaybackShortcutLayer({super.key, required this.child});

  /// App content.
  final Widget child;

  @override
  ConsumerState<PlaybackShortcutLayer> createState() =>
      _PlaybackShortcutLayerState();
}

class _PlaybackShortcutLayerState extends ConsumerState<PlaybackShortcutLayer> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'playback_shortcuts');

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _onKeyEvent,
      child: widget.child,
    );
  }

  bool _isKey(
    KeyEvent event,
    PhysicalKeyboardKey physical,
    LogicalKeyboardKey logical,
  ) => event.physicalKey == physical || event.logicalKey == logical;

  void _focusSearch() {
    ref.read(routerProvider).go('/search');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (searchFocusNode.canRequestFocus) searchFocusNode.requestFocus();
      });
    });
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    final control = keyboard.isControlPressed;
    final shift = keyboard.isShiftPressed;
    final alt = keyboard.isAltPressed;
    final meta = keyboard.isMetaPressed;
    final hasModifier = control || shift || alt || meta;

    // Ctrl+F focuses the search field even from another text input.
    if (control &&
        _isKey(event, PhysicalKeyboardKey.keyF, LogicalKeyboardKey.keyF)) {
      _focusSearch();
      return KeyEventResult.handled;
    }
    if (isTextInputFocused()) return KeyEventResult.ignored;

    final notifier = ref.read(playbackProvider.notifier);

    // Media keys also work through the in-app layer (hardware keys are
    // additionally registered with hotkey_manager on Windows).
    if (event.logicalKey == LogicalKeyboardKey.mediaPlayPause) {
      notifier.togglePlay();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.mediaTrackNext) {
      notifier.next();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.mediaTrackPrevious) {
      notifier.previous();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.mediaStop) {
      notifier.pause();
      return KeyEventResult.handled;
    }

    // Ctrl/Shift + Left/Right: previous / next track.
    final isLeft = _isKey(
      event,
      PhysicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowLeft,
    );
    final isRight = _isKey(
      event,
      PhysicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowRight,
    );
    if (control || shift) {
      if (isLeft && !alt && !meta) {
        notifier.previous();
        return KeyEventResult.handled;
      }
      if (isRight && !alt && !meta) {
        notifier.next();
        return KeyEventResult.handled;
      }
    }
    if (alt || meta) return KeyEventResult.ignored;

    final isUp = _isKey(
      event,
      PhysicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowUp,
    );
    final isDown = _isKey(
      event,
      PhysicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowDown,
    );
    final keyM = _isKey(
      event,
      PhysicalKeyboardKey.keyM,
      LogicalKeyboardKey.keyM,
    );
    final keyL = _isKey(
      event,
      PhysicalKeyboardKey.keyL,
      LogicalKeyboardKey.keyL,
    );
    final keyD = _isKey(
      event,
      PhysicalKeyboardKey.keyD,
      LogicalKeyboardKey.keyD,
    );
    final space = _isKey(
      event,
      PhysicalKeyboardKey.space,
      LogicalKeyboardKey.space,
    );

    // Plain keys must not fire with Ctrl or Shift, except Ctrl+Shift+D.
    final plainModifier = !control && !shift;
    if (space && plainModifier) {
      notifier.togglePlay();
      return KeyEventResult.handled;
    }
    if (isLeft && plainModifier) {
      notifier.seekBackward(const Duration(seconds: 5));
      return KeyEventResult.handled;
    }
    if (isRight && plainModifier) {
      notifier.seekForward(const Duration(seconds: 5));
      return KeyEventResult.handled;
    }
    if (isUp && plainModifier) {
      notifier.nudgeVolume(0.05);
      return KeyEventResult.handled;
    }
    if (isDown && plainModifier) {
      notifier.nudgeVolume(-0.05);
      return KeyEventResult.handled;
    }
    if (keyM && plainModifier) {
      notifier.toggleMute();
      return KeyEventResult.handled;
    }
    if (keyL && plainModifier) {
      notifier.toggleLike();
      return KeyEventResult.handled;
    }
    if (keyD && (plainModifier || (control && shift))) {
      notifier.toggleDislike();
      return KeyEventResult.handled;
    }
    if (hasModifier) return KeyEventResult.ignored;
    return KeyEventResult.ignored;
  }
}
