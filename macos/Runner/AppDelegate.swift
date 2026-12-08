import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// Paths opened before Dart signals readiness. A double-click in Finder can
  /// arrive before the first frame, so they are queued rather than dropped.
  private var pendingFiles: [String] = []

  /// Handles both a cold launch from Finder and documents sent to a running
  /// app. macOS delivers document paths here, not as process arguments.
  override func application(_ application: NSApplication, open urls: [URL]) {
    let paths = urls.map(\.path).filter { !$0.isEmpty }
    guard !paths.isEmpty else { return }
    pendingFiles.append(contentsOf: paths)
    // Bring the existing window forward so the opened document is visible.
    NSApp.activate(ignoringOtherApps: true)
    // Before the window exists the channel is absent; the queued paths are
    // returned by the "ready" reply instead of being lost.
    MacosFileChannel.shared?.deliver()
  }

  /// Returns everything queued so far, so a document is never opened twice.
  fileprivate func drainPendingFiles() -> [String] {
    let paths = pendingFiles
    pendingFiles.removeAll()
    return paths
  }
}

/// Bridges Finder document opens to the `projectviewer/files` method channel.
///
/// Mirrors the Linux runner: Dart calls "ready" once it can accept documents,
/// and later opens arrive as "openFiles" calls. Nothing is delivered before
/// that handshake, which keeps early launches from being lost.
final class MacosFileChannel {
  static var shared: MacosFileChannel?

  private let channel: FlutterMethodChannel
  private unowned let delegate: AppDelegate

  /// Set once Dart calls "ready"; until then opens stay queued in the delegate.
  private var listening = false

  init(messenger: FlutterBinaryMessenger, delegate: AppDelegate) {
    self.delegate = delegate
    channel = FlutterMethodChannel(
      name: "projectviewer/files",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "ready" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let self else {
        result([])
        return
      }
      self.listening = true
      // Dart is now listening: hand over anything queued during launch.
      result(self.delegate.drainPendingFiles())
    }
  }

  /// Delivers documents queued after Dart reported it was ready. Before the
  /// handshake the delegate keeps them for the "ready" reply instead.
  func deliver() {
    guard listening else { return }
    let pending = delegate.drainPendingFiles()
    guard !pending.isEmpty else { return }
    channel.invokeMethod("openFiles", arguments: pending)
  }
}
