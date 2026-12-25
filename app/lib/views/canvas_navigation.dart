/// Zoom and pan of the canvas: the camera only. The camera never changes the reading, the
/// notation or the trail; the contract records view and coordinate, not the camera, and moving it
/// is not a decision. Thumbnails draw their own fit and ignore it.
library;

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../preferences/keymap.dart';
import '../preferences/keymap_flutter.dart';
import '../preferences/preferences_scope.dart';
import 'playback.dart';

/// Where the canvas is looked at from: `screen = offset + scale · canvas`.
final class CanvasCamera extends ChangeNotifier {
  static const minScale = 0.1;
  static const maxScale = 40.0;

  double _scale = 1;
  Offset _offset = Offset.zero;

  double get scale => _scale;
  Offset get offset => _offset;
  bool get fitted => _scale == 1 && _offset == Offset.zero;

  Matrix4 get transform => Matrix4.identity()
    ..translateByDouble(_offset.dx, _offset.dy, 0, 1)
    ..scaleByDouble(_scale, _scale, 1, 1);

  /// The canvas point drawn at [screen].
  Offset toCanvas(Offset screen) => (screen - _offset) / _scale;

  /// Zooms by [factor], keeping the canvas point under [focal] where it is.
  void zoomAbout(Offset focal, double factor) {
    final next = (_scale * factor).clamp(minScale, maxScale);
    if (next == _scale) return;
    _offset = focal - (focal - _offset) * (next / _scale);
    _scale = next;
    notifyListeners();
  }

  void pan(Offset delta) {
    if (delta == Offset.zero) return;
    _offset += delta;
    notifyListeners();
  }

  /// Back to the drawing's own fit.
  void fit() {
    if (fitted) return;
    _scale = 1;
    _offset = Offset.zero;
    notifyListeners();
  }
}

class ZoomInIntent extends Intent {
  const ZoomInIntent();
}

class ZoomOutIntent extends Intent {
  const ZoomOutIntent();
}

class ZoomFitIntent extends Intent {
  const ZoomFitIntent();
}

/// Zoom and pan for [child], the canvas:
///
/// * Ctrl/⌘ + wheel, pinch and trackpad pinch zoom about the pointer;
/// * the keymap's zoom commands (+ and −) zoom about the centre, and 0 fits, while focus is
///   inside the canvas;
/// * a middle-button drag, or a drag while Space is held, pans. A tap of Space (released within
///   [tapLimit] without a drag) is the keymap's play command, sent as [PlayIntent].
class CanvasNavigator extends StatefulWidget {
  const CanvasNavigator({
    super.key,
    required this.camera,
    required this.child,
    this.keymap,
    this.focusNode,
    this.tapLimit = const Duration(milliseconds: 250),
  });

  final CanvasCamera camera;
  final Widget child;

  /// The bindings to use; by default the preferences' keymap, or the catalogue's defaults.
  final Keymap? keymap;
  final FocusNode? focusNode;
  final Duration tapLimit;

  @override
  State<CanvasNavigator> createState() => _CanvasNavigatorState();
}

class _CanvasNavigatorState extends State<CanvasNavigator> {
  static const _step = 1.25;

  final _touches = <int, Offset>{};
  int? _panning;
  bool _spaceHeld = false;
  bool _spaceDragged = false;
  Duration? _spaceDown;

  /// A trackpad pinch's scale so far; its events carry the total, not the change.
  double _pinch = 1;

  CanvasCamera get _camera => widget.camera;

  Keymap _keymap(BuildContext context) =>
      widget.keymap ??
      PreferencesScope.maybeOf(context)?.keymap ??
      Keymap(desktopPlatform);

  bool _spacePlays(Keymap keymap) =>
      keymap.bindings('canvas.play').any((chord) => chord.id == 'Space');

  KeyEventResult _key(FocusNode node, KeyEvent event, Keymap keymap) {
    if (event.logicalKey != LogicalKeyboardKey.space) {
      return KeyEventResult.ignored;
    }
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused != null &&
        (focused.widget is EditableText ||
            focused.findAncestorWidgetOfExactType<EditableText>() != null)) {
      return KeyEventResult.ignored;
    }
    switch (event) {
      case KeyDownEvent():
        setState(() {
          _spaceHeld = true;
          _spaceDragged = false;
          _spaceDown = event.timeStamp;
        });
      case KeyRepeatEvent():
        break;
      case KeyUpEvent():
        final tap =
            !_spaceDragged &&
            _spaceDown != null &&
            event.timeStamp - _spaceDown! <= widget.tapLimit;
        setState(() {
          _spaceHeld = false;
          _spaceDown = null;
          if (_panning != null && !_touches.containsKey(_panning)) {
            _panning = null;
          }
        });
        if (tap && _spacePlays(keymap) && node.context != null) {
          Actions.maybeInvoke(node.context!, const PlayIntent());
        }
    }
    return _spacePlays(keymap)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  void _down(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.touch) {
      _touches[event.pointer] = event.localPosition;
      return;
    }
    if (event.buttons & kMiddleMouseButton != 0 ||
        (_spaceHeld && event.buttons & kPrimaryButton != 0)) {
      _panning = event.pointer;
    }
  }

  void _move(PointerMoveEvent event) {
    if (event.pointer == _panning) {
      if (_spaceHeld) _spaceDragged = true;
      _camera.pan(event.localDelta);
      return;
    }
    final last = _touches[event.pointer];
    if (last == null) return;
    if (_touches.length >= 2) {
      final other = _touches.entries
          .firstWhere((entry) => entry.key != event.pointer)
          .value;
      final before = (last - other).distance;
      final after = (event.localPosition - other).distance;
      final middleBefore = (last + other) / 2;
      final middleAfter = (event.localPosition + other) / 2;
      _camera.pan(middleAfter - middleBefore);
      if (before > 0 && after > 0) {
        _camera.zoomAbout(middleAfter, after / before);
      }
    }
    _touches[event.pointer] = event.localPosition;
  }

  void _up(PointerEvent event) {
    _touches.remove(event.pointer);
    if (event.pointer == _panning) _panning = null;
  }

  void _signal(PointerSignalEvent event) {
    switch (event) {
      case PointerScrollEvent(:final scrollDelta, :final localPosition)
          when HardwareKeyboard.instance.isControlPressed ||
              HardwareKeyboard.instance.isMetaPressed:
        GestureBinding.instance.pointerSignalResolver.register(event, (_) {
          _camera.zoomAbout(localPosition, math.exp(-scrollDelta.dy / 240));
        });
      case PointerScaleEvent(:final scale, :final localPosition):
        GestureBinding.instance.pointerSignalResolver.register(event, (_) {
          _camera.zoomAbout(localPosition, scale);
        });
      default:
        break;
    }
  }

  Offset _centre(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    return box == null ? Offset.zero : box.size.center(Offset.zero);
  }

  @override
  Widget build(BuildContext context) {
    final keymap = _keymap(context);
    return Shortcuts(
      shortcuts: {
        ...shortcutsFor(keymap, const {
          'canvas.zoomIn': ZoomInIntent(),
          'canvas.zoomOut': ZoomOutIntent(),
        }, scope: CommandScope.canvas),
        const SingleActivator(LogicalKeyboardKey.digit0): const ZoomFitIntent(),
        const SingleActivator(LogicalKeyboardKey.numpad0):
            const ZoomFitIntent(),
      },
      child: Actions(
        actions: {
          ZoomInIntent: CallbackAction<ZoomInIntent>(
            onInvoke: (_) => _camera.zoomAbout(_centre(context), _step),
          ),
          ZoomOutIntent: CallbackAction<ZoomOutIntent>(
            onInvoke: (_) => _camera.zoomAbout(_centre(context), 1 / _step),
          ),
          ZoomFitIntent: CallbackAction<ZoomFitIntent>(
            onInvoke: (_) => _camera.fit(),
          ),
        },
        child: Focus(
          focusNode: widget.focusNode,
          onKeyEvent: (node, event) => _key(node, event, keymap),
          child: Listener(
            onPointerDown: _down,
            onPointerMove: _move,
            onPointerUp: _up,
            onPointerCancel: _up,
            onPointerSignal: _signal,
            onPointerPanZoomStart: (_) => _pinch = 1,
            onPointerPanZoomUpdate: (event) {
              _camera.pan(event.localPanDelta);
              if (event.scale != _pinch && event.scale > 0) {
                _camera.zoomAbout(event.localPosition, event.scale / _pinch);
                _pinch = event.scale;
              }
            },
            child: MouseRegion(
              cursor: _spaceHeld
                  ? (_panning == null
                        ? SystemMouseCursors.grab
                        : SystemMouseCursors.grabbing)
                  : MouseCursor.defer,
              child: AbsorbPointer(
                absorbing: _spaceHeld,
                child: ClipRect(
                  child: ListenableBuilder(
                    listenable: _camera,
                    builder: (context, child) =>
                        Transform(transform: _camera.transform, child: child),
                    child: widget.child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
