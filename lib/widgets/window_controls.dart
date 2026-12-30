import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'design_system.dart';

const MethodChannel _windowChannel = MethodChannel('projectviewer/window');

/// True on desktop runners that hide their native title bar.
bool get hasCustomWindowControls =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows);

/// Adds desktop resize handles and clips the Linux window surface.
class WindowFrame extends StatefulWidget {
  const WindowFrame({super.key, required this.child});

  final Widget child;

  @override
  State<WindowFrame> createState() => _WindowFrameState();
}

class _WindowFrameState extends State<WindowFrame> {
  bool expanded = false;

  final bool enabled = hasCustomWindowControls;
  final bool clipCorners =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

  @override
  void initState() {
    super.initState();
    if (enabled) {
      _windowChannel.setMethodCallHandler((call) async {
        if (call.method == 'expandedChanged' && mounted) {
          setState(() => expanded = call.arguments == true);
        }
      });
      unawaited(_refreshExpanded());
    }
  }

  Future<void> _refreshExpanded() async {
    try {
      final value = await _windowChannel.invokeMethod<bool>('isExpanded');
      if (mounted && value != null) setState(() => expanded = value);
    } on PlatformException catch (_) {
      // Keep the default corners if native window state is unavailable.
    } on MissingPluginException catch (_) {
      // Widget tests do not register a native window channel.
    }
  }

  @override
  void dispose() {
    if (enabled) _windowChannel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!enabled) return widget.child;
    final content = Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (!expanded) ...[
          _resizeCorner(
            'topLeft',
            Alignment.topLeft,
            SystemMouseCursors.resizeUpLeftDownRight,
          ),
          _resizeCorner(
            'topRight',
            Alignment.topRight,
            SystemMouseCursors.resizeUpRightDownLeft,
          ),
          _resizeCorner(
            'bottomLeft',
            Alignment.bottomLeft,
            SystemMouseCursors.resizeUpRightDownLeft,
          ),
          _resizeCorner(
            'bottomRight',
            Alignment.bottomRight,
            SystemMouseCursors.resizeUpLeftDownRight,
          ),
        ],
      ],
    );
    return clipCorners
        ? ClipRRect(
            borderRadius: BorderRadius.circular(expanded ? 0 : 12),
            child: content,
          )
        : content;
  }

  Widget _resizeCorner(
    String corner,
    Alignment alignment,
    MouseCursor cursor,
  ) => Align(
    alignment: alignment,
    child: MouseRegion(
      cursor: cursor,
      child: Listener(
        key: ValueKey('window-resize-$corner'),
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          if (event.buttons == kPrimaryMouseButton) {
            unawaited(
              _windowChannel
                  .invokeMethod<void>('startResize', corner)
                  .catchError((_) {}),
            );
          }
        },
        child: const SizedBox(width: 20, height: 20),
      ),
    ),
  );
}

/// Makes an existing app header draggable without adding a second title bar.
class WindowDragRegion extends StatelessWidget {
  const WindowDragRegion({super.key, required this.child, this.enabled = true});

  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onPanStart: enabled ? (_) => _invokeWindowMethod('startDrag') : null,
    child: child,
  );
}

/// Compact minimize, maximize/restore and close controls for an app header.
class WindowControls extends StatefulWidget {
  const WindowControls({super.key, this.onClose});

  final VoidCallback? onClose;

  @override
  State<WindowControls> createState() => _WindowControlsState();
}

class _WindowControlsState extends State<WindowControls> {
  bool maximized = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshMaximized());
  }

  Future<void> _refreshMaximized() async {
    try {
      final value = await _windowChannel.invokeMethod<bool>('isMaximized');
      if (mounted && value != null) setState(() => maximized = value);
    } on PlatformException catch (_) {
      // Widget tests do not register a native window channel.
    } on MissingPluginException catch (_) {
      // Non-desktop runners do not register a native window channel.
    }
  }

  Future<void> _toggleMaximize() async {
    try {
      final value = await _windowChannel.invokeMethod<bool>('toggleMaximize');
      if (mounted && value != null) setState(() => maximized = value);
    } on PlatformException catch (_) {
      // Keep the app header responsive if a runner does not expose the channel.
    } on MissingPluginException catch (_) {
      // Keep the app header responsive if a runner does not expose the channel.
    }
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _WindowButton(
        label: '最小化',
        icon: Icons.remove_rounded,
        onPressed: () => _invokeWindowMethod('minimize'),
      ),
      _WindowButton(
        label: maximized ? '还原' : '最大化',
        icon: maximized ? Icons.filter_none_rounded : Icons.crop_square_rounded,
        onPressed: _toggleMaximize,
      ),
      _WindowButton(
        label: '关闭',
        icon: Icons.close_rounded,
        close: true,
        onPressed: widget.onClose ?? () => _invokeWindowMethod('close'),
      ),
    ],
  );
}

Future<void> closeNativeWindow() async {
  try {
    await _windowChannel.invokeMethod<void>('close');
  } catch (_) {
    // Window channels are unavailable in tests and unsupported runners.
  }
}

void _invokeWindowMethod(String method) {
  unawaited(_windowChannel.invokeMethod<void>(method).catchError((_) {}));
}

class _WindowButton extends StatefulWidget {
  const _WindowButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.close = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool close;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = LensColors.of(context);
    final background = !hovered
        ? Colors.transparent
        : widget.close
        ? const Color(0xFFE81123)
        : palette.track;
    final foreground = hovered && widget.close ? Colors.white : palette.text;
    return Semantics(
      button: true,
      label: widget.label,
      child: Tooltip(
        message: widget.label,
        child: MouseRegion(
          onEnter: (_) => setState(() => hovered = true),
          onExit: (_) => setState(() => hovered = false),
          child: SizedBox(
            width: 46,
            height: 42,
            child: Material(
              color: background,
              child: InkWell(
                onTap: widget.onPressed,
                child: Center(
                  child: Icon(widget.icon, size: 16, color: foreground),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
