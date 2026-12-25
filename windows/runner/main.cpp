#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <roapi.h>
#include <algorithm>
#include <functional>

#include "flutter_window.h"
#include "utils.h"
#include "reminders.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  const auto runtime = ::RoInitialize(RO_INIT_SINGLETHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // Allow separate portable installs, but restore this install's tray window.
  wchar_t path[32768] = {};
  GetModuleFileNameW(nullptr, path, ARRAYSIZE(path));
  const auto property =
      L"Dayloom." + std::to_wstring(std::hash<std::wstring>{}(path));
  HWND other = nullptr;
  while ((other = FindWindowExW(nullptr, other,
                                L"FLUTTER_RUNNER_WIN32_WINDOW", L"Dayloom"))) {
    if (!GetPropW(other, property.c_str())) continue;
    if (std::find(command_line_arguments.begin(), command_line_arguments.end(),
                  "--silent") == command_line_arguments.end()) {
      ShowWindowAsync(other, IsIconic(other) ? SW_RESTORE : SW_SHOW);
      SetForegroundWindow(other);
    }
    return EXIT_SUCCESS;
  }
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  dayloom::SetNotificationIdentity();
  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1180, 780);
  if (!window.Create(L"Dayloom", origin, size)) {
    return EXIT_FAILURE;
  }
  SetPropW(window.GetHandle(), property.c_str(), window.GetHandle());
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (SUCCEEDED(runtime)) ::RoUninitialize();
  return EXIT_SUCCESS;
}

