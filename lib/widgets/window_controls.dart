import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'design_system.dart';

const MethodChannel _windowChannel = MethodChannel('projectviewer/window');

/// True on desktop runners that hide their native title bar.
bool get hasCustomWindowControls =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows);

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
  const WindowControls({super.key});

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
        onPressed: () => _invokeWindowMethod('close'),
      ),
    ],
  );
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
