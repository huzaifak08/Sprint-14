#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "one_window.h"
#include "window_place.h"

namespace {

// Smaller than this, the pages get hard to use. In units of 1/96 inch.
constexpr int kLeastWidth = 760;
constexpr int kLeastHeight = 560;

}  // namespace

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
  media_tools_ = std::make_unique<MediaTools>(
      flutter_controller_->engine()->messenger(), GetHandle());
  store_updates_ = std::make_unique<StoreUpdates>(
      flutter_controller_->engine()->messenger(), GetHandle());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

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
  media_tools_ = nullptr;
  store_updates_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == ShowYourselfMessage()) {  // the app was opened again
    if (IsIconic(hwnd)) {
      ShowWindow(hwnd, SW_RESTORE);
    }
    SetForegroundWindow(hwnd);
    return TRUE;
  }
  if (MediaTools::HandleMessage(message, lparam)) {
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_GETMINMAXINFO: {
      const int dpi = static_cast<int>(GetDpiForWindow(hwnd));
      auto* limits = reinterpret_cast<MINMAXINFO*>(lparam);
      limits->ptMinTrackSize.x = MulDiv(kLeastWidth, dpi, 96);
      limits->ptMinTrackSize.y = MulDiv(kLeastHeight, dpi, 96);
      return 0;
    }
    // After moving or resizing it, and when it closes: an update ends the app
    // without closing the window first.
    case WM_EXITSIZEMOVE:
    case WM_CLOSE:
      SaveWindowPlace(hwnd);
      break;
    case WM_SIZE:
      if (IsWindowVisible(hwnd) &&
          (wparam == SIZE_MAXIMIZED || wparam == SIZE_RESTORED)) {
        SaveWindowPlace(hwnd);
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
