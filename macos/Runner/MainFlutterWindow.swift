import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  /// Retained for the window's lifetime; Flutter does not own the channel.
  private var windowChannel: MacosWindowChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    // Same 640x480 minimum as the Linux and Windows runners.
    self.contentMinSize = NSSize(width: 640, height: 480)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let messenger = flutterViewController.engine.binaryMessenger
    if let delegate = NSApplication.shared.delegate as? AppDelegate {
      MacosFileChannel.shared = MacosFileChannel(
        messenger: messenger,
        delegate: delegate
      )
    }
    windowChannel = MacosWindowChannel(messenger: messenger)

    super.awakeFromNib()
  }
}

/// Implements the window actions Dart uses on desktop.
///
/// macOS keeps the standard traffic-light title bar, so the custom minimize,
/// maximize and drag calls are answered as no-ops instead of failing: the Dart
/// widgets only call them when `hasCustomWindowControls` is true. "close" is
/// required because the updater uses it to quit before replacing the bundle.
final class MacosWindowChannel {
  private let channel: FlutterMethodChannel

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "projectviewer/window",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "close":
        // The updater waits for this process to exit before replacing the
        // bundle, so terminate without waiting on any window bookkeeping.
        result(nil)
        NSApplication.shared.terminate(nil)
        // terminate is asynchronous when a delegate defers it; exiting too keeps
        // the handoff from stalling if a window is still considered open.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
          exit(EXIT_SUCCESS)
        }
      case "isExpanded":
        let window = NSApplication.shared.mainWindow
        result(window?.styleMask.contains(.fullScreen) ?? false)
      case "isMaximized":
        let window = NSApplication.shared.mainWindow
        result(window?.isZoomed ?? false)
      case "minimize", "toggleMaximize", "startResize", "startDrag":
        // The native title bar already provides these controls.
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
