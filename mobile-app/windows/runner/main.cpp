#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <windows.h>

#include <algorithm>

#include "flutter_window.h"
#include "utils.h"

namespace {

// Ensure Per-Monitor V2 DPI awareness before querying monitor metrics or
// creating the main window (complements runner.exe.manifest).
void EnsurePerMonitorV2DpiAwareness() {
#ifdef DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2
  HMODULE user32 = ::GetModuleHandleW(L"user32.dll");
  if (!user32) {
    return;
  }
  using SetProcessDpiAwarenessContextFn = BOOL(WINAPI*)(DPI_AWARENESS_CONTEXT);
  auto set_dpi_context = reinterpret_cast<SetProcessDpiAwarenessContextFn>(
      ::GetProcAddress(user32, "SetProcessDpiAwarenessContext"));
  if (set_dpi_context != nullptr) {
    set_dpi_context(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  }
#endif
}

Win32Window::Point ComputeCenteredOrigin(const Win32Window::Size& logical_size) {
  const POINT anchor = {0, 0};
  HMONITOR monitor = ::MonitorFromPoint(anchor, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO monitor_info{};
  monitor_info.cbSize = sizeof(monitor_info);
  if (!::GetMonitorInfoW(monitor, &monitor_info)) {
    return Win32Window::Point(40, 40);
  }

  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const double scale = dpi > 0 ? (dpi / 96.0) : 1.0;

  const int work_left = static_cast<int>(monitor_info.rcWork.left / scale);
  const int work_top = static_cast<int>(monitor_info.rcWork.top / scale);
  const int work_width = static_cast<int>(
      (monitor_info.rcWork.right - monitor_info.rcWork.left) / scale);
  const int work_height = static_cast<int>(
      (monitor_info.rcWork.bottom - monitor_info.rcWork.top) / scale);

  const int target_x =
      work_left + std::max(0, (work_width - static_cast<int>(logical_size.width)) / 2);
  const int target_y =
      work_top + std::max(0, (work_height - static_cast<int>(logical_size.height)) / 2);

  return Win32Window::Point(
      static_cast<unsigned int>(std::max(0, target_x)),
      static_cast<unsigned int>(std::max(0, target_y)));
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  EnsurePerMonitorV2DpiAwareness();

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  const Win32Window::Size size(1280, 720);
  const Win32Window::Point origin = ComputeCenteredOrigin(size);
  if (!window.Create(L"ChuniMate", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
