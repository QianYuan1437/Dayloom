#include "flutter_window.h"
#include "reminders.h"
#include "agenda_widget.h"

#include <optional>
#include <dwmapi.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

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
  dayloom::RegisterReminders(flutter_controller_->engine()->messenger());
  dayloom::RegisterAgendaWidget(flutter_controller_->engine()->messenger());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter::MethodChannel<flutter::EncodableValue> appearance(
      flutter_controller_->engine()->messenger(), "dayloom/appearance",
      &flutter::StandardMethodCodec::GetInstance());
  appearance.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "resetBackdrop") {
      result->NotImplemented();
      return;
    }
    // flutter_acrylic leaves the Windows 11 system backdrop active when
    // switching from mica/acrylic back to a transparent or solid window.
    constexpr DWORD kSystemBackdropType = 38;
    constexpr int kNone = 1;
    DwmSetWindowAttribute(GetHandle(), kSystemBackdropType, &kNone,
                          sizeof(kNone));
    result->Success();
  });

  // Dart decides whether to show the first frame or start in the tray.
  flutter_controller_->ForceRedraw();

  return true;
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
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
