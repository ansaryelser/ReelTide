#include "flutter_window.h"

#include <optional>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>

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
  // Register only when Dart has finished preparing the playback runtime.
  auto* engine = flutter_controller_->engine();
  flutter::MethodChannel<flutter::EncodableValue> bootstrap(
      engine->messenger(), "reeltide/bootstrap",
      &flutter::StandardMethodCodec::GetInstance());
  bootstrap.SetMethodCallHandler(
      [engine, ready = false](const auto& call, auto result) mutable {
        if (call.method_name() != "registerPlugins") {
          result->NotImplemented();
          return;
        }
        if (!ready) {
          HMODULE video = LoadLibraryExW(
              L"media_kit_video_plugin.dll", nullptr,
              LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
          if (!video) {
            result->Error("player_unavailable", std::to_string(GetLastError()));
            return;
          }
          RegisterPlugins(engine);
          FreeLibrary(video);
          ready = true;
        }
        // Flutter provides this value from pubspec.yaml at build time.
        result->Success(flutter::EncodableValue(FLUTTER_VERSION));
      });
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

// Only handle key presses for this app's own focused Flutter view.
// Dispatch before TranslateMessage so an active IME cannot swallow Ctrl+K.
void FlutterWindow::HandleSearchShortcut(const MSG& message) {
  if (!flutter_controller_ || message.message != WM_KEYDOWN ||
      (message.wParam != 'K' && message.wParam != 'F') ||
      message.hwnd != flutter_controller_->view()->GetNativeWindow() ||
      !(GetKeyState(VK_CONTROL) & 0x8000) ||
      (GetKeyState(VK_MENU) & 0x8000) || (GetKeyState(VK_SHIFT) & 0x8000) ||
      (message.lParam & (1 << 30))) {
    return;
  }
  flutter::MethodChannel<flutter::EncodableValue> channel(
      flutter_controller_->engine()->messenger(), "reeltide/window",
      &flutter::StandardMethodCodec::GetInstance());
  channel.InvokeMethod("focusSearch", nullptr);
}

void FlutterWindow::OnDestroy() {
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
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_GETMINMAXINFO: {
      auto bounds = reinterpret_cast<MINMAXINFO*>(lparam);
      const auto dpi = FlutterDesktopGetDpiForMonitor(
          MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST));
      bounds->ptMinTrackSize = {MulDiv(760, dpi, 96), MulDiv(520, dpi, 96)};
      return 0;
    }
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
