#include "flutter_window.h"

#include <optional>
#include <variant>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  window_channel_ = std::make_unique<
      flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "projectviewer/window",
      &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HWND hwnd = GetHandle();
        const std::string& method = call.method_name();
        if (method == "minimize") {
          ShowWindow(hwnd, SW_MINIMIZE);
          result->Success(flutter::EncodableValue());
        } else if (method == "toggleMaximize") {
          const bool maximize = IsZoomed(hwnd) == FALSE;
          ShowWindow(hwnd, maximize ? SW_MAXIMIZE : SW_RESTORE);
          result->Success(flutter::EncodableValue(maximize));
        } else if (method == "isMaximized" || method == "isExpanded") {
          result->Success(flutter::EncodableValue(IsZoomed(hwnd) != FALSE));
        } else if (method == "startResize") {
          const auto* edge = call.arguments()
              ? std::get_if<std::string>(call.arguments()) : nullptr;
          WPARAM hit_test = 0;
          if (edge != nullptr) {
            if (*edge == "topLeft") {
              hit_test = HTTOPLEFT;
            } else if (*edge == "topRight") {
              hit_test = HTTOPRIGHT;
            } else if (*edge == "bottomLeft") {
              hit_test = HTBOTTOMLEFT;
            } else if (*edge == "bottomRight") {
              hit_test = HTBOTTOMRIGHT;
            }
          }
          if (hit_test == 0) {
            result->Error("invalid_arguments", "Expected a window corner");
            return;
          }
          POINT cursor{};
          if (!IsZoomed(hwnd) && !IsIconic(hwnd) && GetCursorPos(&cursor)) {
            // Complete the call before entering the modal native sizing loop.
            result->Success(flutter::EncodableValue());
            ReleaseCapture();
            SendMessage(hwnd, WM_NCLBUTTONDOWN, hit_test,
                        MAKELPARAM(cursor.x, cursor.y));
          } else {
            result->Success(flutter::EncodableValue());
          }
        } else if (method == "startDrag") {
          POINT cursor{};
          GetCursorPos(&cursor);
          ReleaseCapture();
          SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION,
                      MAKELPARAM(cursor.x, cursor.y));
          result->Success(flutter::EncodableValue());
        } else if (method == "close") {
          result->Success(flutter::EncodableValue());
          PostMessage(hwnd, WM_CLOSE, 0, 0);
        } else {
          result->NotImplemented();
        }
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  window_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    // These messages must reach the runner even when Flutter handles them, so
    // size persistence, DPI handling, and native sizing constraints still run.
    if (result && message != WM_SIZE && message != WM_DPICHANGED &&
        message != WM_GETMINMAXINFO && message != WM_CLOSE &&
        message != WM_DESTROY) {
      return *result;
    }
  }

  switch (message) {
    case WM_SIZE:
      if (window_channel_) {
        window_channel_->InvokeMethod(
            "expandedChanged",
            std::make_unique<flutter::EncodableValue>(IsZoomed(hwnd) != FALSE));
      }
      break;
    case WM_FONTCHANGE:
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
