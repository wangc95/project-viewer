#include "win32_window.h"

#include <dwmapi.h>
#include <flutter_windows.h>

#include <algorithm>
#include <cmath>

#include "resource.h"

namespace {

/// Window attribute that enables dark mode window decorations.
///
/// Redefined in case the developer's machine has a Windows SDK older than
/// version 10.0.22000.0.
/// See: https://docs.microsoft.com/windows/win32/api/dwmapi/ne-dwmapi-dwmwindowattribute
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

/// Registry key for app theme preference.
///
/// A value of 0 indicates apps should use dark mode. A non-zero or missing
/// value indicates apps should use light mode.
constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
  L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] = L"AppsUseLightTheme";

constexpr const wchar_t kWindowSettingsRegKey[] = L"Software\\ProjectViewer";
constexpr const wchar_t kWindowWidthRegValue[] = L"AppWindowWidth";
constexpr const wchar_t kWindowHeightRegValue[] = L"AppWindowHeight";
constexpr int kMinWindowWidth = 640;
constexpr int kMinWindowHeight = 480;
constexpr DWORD kMaxSavedWindowDimension = 32768;

bool ReadWindowSize(DWORD* width, DWORD* height) {
  DWORD width_bytes = sizeof(*width);
  DWORD height_bytes = sizeof(*height);
  return RegGetValueW(HKEY_CURRENT_USER, kWindowSettingsRegKey,
                      kWindowWidthRegValue, RRF_RT_REG_DWORD, nullptr, width,
                      &width_bytes) == ERROR_SUCCESS &&
         RegGetValueW(HKEY_CURRENT_USER, kWindowSettingsRegKey,
                      kWindowHeightRegValue, RRF_RT_REG_DWORD, nullptr, height,
                      &height_bytes) == ERROR_SUCCESS &&
         *width > 0 && *height > 0 &&
         *width <= kMaxSavedWindowDimension &&
         *height <= kMaxSavedWindowDimension;
}

RECT GetMonitorWorkArea(HMONITOR monitor) {
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (GetMonitorInfoW(monitor, &info)) {
    return info.rcWork;
  }
  RECT work_area{0, 0, GetSystemMetrics(SM_CXSCREEN),
                 GetSystemMetrics(SM_CYSCREEN)};
  SystemParametersInfoW(SPI_GETWORKAREA, 0, &work_area, 0);
  return work_area;
}

// The number of Win32Window objects that currently exist.
static int g_active_window_count = 0;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

// Scale helper to convert logical scaler values to physical using passed in
// scale factor
int Scale(int source, double scale_factor) {
  return static_cast<int>(source * scale_factor);
}

// Dynamically loads the |EnableNonClientDpiScaling| from the User32 module.
// This API is only needed for PerMonitor V1 awareness mode.
void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  HMODULE user32_module = LoadLibraryA("User32.dll");
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
  }
  FreeLibrary(user32_module);
}

}  // namespace

// Manages the Win32Window's window class registration.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  // Returns the singleton registrar instance.
  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  // Returns the name of the window class, registering the class if it hasn't
  // previously been registered.
  const wchar_t* GetWindowClass();

  // Unregisters the window class. Should only be called if there are no
  // instances of the window.
  void UnregisterWindowClass();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;

  bool class_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass() {
  if (!class_registered_) {
    WNDCLASS window_class{};
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kWindowClassName;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.hIcon =
        LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
    window_class.hbrBackground = 0;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    RegisterClass(&window_class);
    class_registered_ = true;
  }
  return kWindowClassName;
}

void WindowClassRegistrar::UnregisterWindowClass() {
  UnregisterClass(kWindowClassName, nullptr);
  class_registered_ = false;
}

Win32Window::Win32Window() {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

bool Win32Window::Create(const std::wstring& title,
                         const Point& origin,
                         const Size& size) {
  Destroy();

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();

  const POINT target_point = {static_cast<LONG>(origin.x),
                              static_cast<LONG>(origin.y)};
  HMONITOR monitor = MonitorFromPoint(target_point, MONITOR_DEFAULTTONEAREST);
  window_dpi_ = FlutterDesktopGetDpiForMonitor(monitor);
  if (window_dpi_ == 0) {
    window_dpi_ = 96;
  }
  const double scale_factor = window_dpi_ / 96.0;
  const RECT work_area = GetMonitorWorkArea(monitor);
  const int max_width = work_area.right - work_area.left;
  const int max_height = work_area.bottom - work_area.top;
  DWORD width = size.width;
  DWORD height = size.height;
  DWORD saved_width = 0;
  DWORD saved_height = 0;
  if (ReadWindowSize(&saved_width, &saved_height)) {
    width = saved_width;
    height = saved_height;
  }
  const int physical_width = std::clamp(
      Scale(static_cast<int>(width), scale_factor),
      std::min(Scale(kMinWindowWidth, scale_factor), max_width), max_width);
  const int physical_height = std::clamp(
      Scale(static_cast<int>(height), scale_factor),
      std::min(Scale(kMinWindowHeight, scale_factor), max_height), max_height);
  const int x = std::clamp(Scale(origin.x, scale_factor),
                           static_cast<int>(work_area.left),
                           static_cast<int>(work_area.right) - physical_width);
  const int y = std::clamp(Scale(origin.y, scale_factor),
                           static_cast<int>(work_area.top),
                           static_cast<int>(work_area.bottom) - physical_height);

  // Creation sends WM_SIZE synchronously. Only cache sizes after it succeeds.
  window_initialized_ = false;
  dpi_change_in_progress_ = false;
  normal_window_size_ = Size(0, 0);
  HWND window = CreateWindow(
      window_class, title.c_str(), WS_OVERLAPPEDWINDOW & ~WS_CAPTION,
      x, y, physical_width, physical_height,
      nullptr, nullptr, GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  UpdateTheme(window);

  // Windows 11 rounds the native frame and restores square corners when maximized.
  // Older Windows versions ignore this unsupported DWM attribute.
  constexpr DWORD kWindowCornerPreference = 33;
  const DWORD round_corners = 2;
  DwmSetWindowAttribute(window, kWindowCornerPreference, &round_corners,
                        sizeof(round_corners));

  // The native handle is now initialized; cache before OnCreate can show it.
  window_initialized_ = true;
  CacheNormalWindowSize();
  if (!OnCreate()) {
    window_initialized_ = false;
    return false;
  }
  return true;
}

bool Win32Window::Show() {
  return ShowWindow(window_handle_, SW_SHOWNORMAL);
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT
Win32Window::MessageHandler(HWND hwnd,
                            UINT const message,
                            WPARAM const wparam,
                            LPARAM const lparam) noexcept {
  switch (message) {
    case WM_CLOSE:
      CacheNormalWindowSize();
      SaveNormalWindowSize();
      break;

    case WM_DESTROY:
      window_initialized_ = false;
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_GETMINMAXINFO: {
      // Preserve the default monitor-relative maximized position and size.
      DefWindowProc(hwnd, message, wparam, lparam);
      auto bounds = reinterpret_cast<MINMAXINFO*>(lparam);
      const RECT work_area = GetMonitorWorkArea(
          MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST));
      const LONG max_width = work_area.right - work_area.left;
      const LONG max_height = work_area.bottom - work_area.top;
      const double scale_factor = window_dpi_ / 96.0;
      bounds->ptMinTrackSize.x = std::min(
          static_cast<LONG>(Scale(kMinWindowWidth, scale_factor)), max_width);
      bounds->ptMinTrackSize.y = std::min(
          static_cast<LONG>(Scale(kMinWindowHeight, scale_factor)), max_height);
      bounds->ptMaxTrackSize.x = max_width;
      bounds->ptMaxTrackSize.y = max_height;
      return 0;
    }

    case WM_DPICHANGED: {
      // SetWindowPos sends nested WM_SIZE with a transitional DPI/rectangle.
      const bool was_dpi_change_in_progress = dpi_change_in_progress_;
      dpi_change_in_progress_ = true;
      window_dpi_ = HIWORD(wparam);
      if (window_dpi_ == 0) {
        window_dpi_ = 96;
      }
      auto newRectSize = reinterpret_cast<RECT*>(lparam);
      LONG newWidth = newRectSize->right - newRectSize->left;
      LONG newHeight = newRectSize->bottom - newRectSize->top;

      SetWindowPos(hwnd, nullptr, newRectSize->left, newRectSize->top, newWidth,
                   newHeight, SWP_NOZORDER | SWP_NOACTIVATE);

      dpi_change_in_progress_ = was_dpi_change_in_progress;
      CacheNormalWindowSize();
      return 0;
    }
    case WM_SIZE: {
      if (wparam == SIZE_RESTORED) {
        CacheNormalWindowSize();
      }
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        // Size and position the child window.
        MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, TRUE);
      }
      return 0;
    }

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        SetFocus(child_content_);
      }
      return 0;

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      UpdateTheme(hwnd);
      return 0;
  }

  return DefWindowProc(hwnd, message, wparam, lparam);
}

void Win32Window::CacheNormalWindowSize() {
  if (!window_initialized_ || dpi_change_in_progress_ || !window_handle_ ||
      IsIconic(window_handle_) || IsZoomed(window_handle_)) {
    return;
  }
  RECT frame{};
  if (!GetWindowRect(window_handle_, &frame) || frame.right <= frame.left ||
      frame.bottom <= frame.top) {
    return;
  }
  const auto width = std::lround(
      (frame.right - frame.left) * 96.0 / window_dpi_);
  const auto height = std::lround(
      (frame.bottom - frame.top) * 96.0 / window_dpi_);
  if (width > 0 && height > 0 &&
      width <= static_cast<long>(kMaxSavedWindowDimension) &&
      height <= static_cast<long>(kMaxSavedWindowDimension)) {
    normal_window_size_ = Size(static_cast<unsigned int>(width),
                               static_cast<unsigned int>(height));
  }
}

void Win32Window::SaveNormalWindowSize() {
  if (!window_initialized_ || normal_window_size_.width == 0 ||
      normal_window_size_.height == 0) {
    return;
  }
  HKEY key = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kWindowSettingsRegKey, 0, nullptr, 0,
                       KEY_SET_VALUE, nullptr, &key, nullptr) != ERROR_SUCCESS) {
    return;
  }
  const DWORD width = normal_window_size_.width;
  const DWORD height = normal_window_size_.height;
  RegSetValueExW(key, kWindowWidthRegValue, 0, REG_DWORD,
                 reinterpret_cast<const BYTE*>(&width), sizeof(width));
  RegSetValueExW(key, kWindowHeightRegValue, 0, REG_DWORD,
                 reinterpret_cast<const BYTE*>(&height), sizeof(height));
  RegCloseKey(key);
}

void Win32Window::Destroy() {
  CacheNormalWindowSize();
  SaveNormalWindowSize();
  window_initialized_ = false;
  OnDestroy();

  if (window_handle_) {
    DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  SetParent(content, window_handle_);
  RECT frame = GetClientArea();

  MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
             frame.bottom - frame.top, true);

  SetFocus(child_content_);
}

RECT Win32Window::GetClientArea() {
  RECT frame;
  GetClientRect(window_handle_, &frame);
  return frame;
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

bool Win32Window::OnCreate() {
  // No-op; provided for subclasses.
  return true;
}

void Win32Window::OnDestroy() {
  // No-op; provided for subclasses.
}

void Win32Window::UpdateTheme(HWND const window) {
  DWORD light_mode;
  DWORD light_mode_size = sizeof(light_mode);
  LSTATUS result = RegGetValue(HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
                               kGetPreferredBrightnessRegValue,
                               RRF_RT_REG_DWORD, nullptr, &light_mode,
                               &light_mode_size);

  if (result == ERROR_SUCCESS) {
    BOOL enable_dark_mode = light_mode == 0;
    DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE,
                          &enable_dark_mode, sizeof(enable_dark_mode));
  }
}
