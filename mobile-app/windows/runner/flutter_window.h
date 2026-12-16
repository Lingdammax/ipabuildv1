#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

#include "win32_window.h"

// A window that hosts a Flutter view and manages Windows exclusive fullscreen
// plus anti-touch-edge-gesture protection for rhythm gameplay.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void RegisterDisplayChannel();
  bool SetExclusiveFullscreen(bool enable);
  bool SetTouchGestureGuard(bool enable);
  void ApplyTouchGestureGuards(HWND hwnd, bool enable);
  void RestoreDisplaySettings();
  void CleanupDisplayState(HWND hwnd);
  void HandleWindowActivationChange(HWND hwnd, bool active);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // MethodChannel 'chuniport/windows_display'.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      display_channel_;

  // Exclusive fullscreen & anti-touch-gesture state.
  bool exclusive_fullscreen_ = false;
  bool touch_gesture_guard_enabled_ = false;
  bool has_saved_window_state_ = false;
  bool has_saved_dev_mode_ = false;
  bool display_mode_changed_ = false;

  WINDOWPLACEMENT saved_window_placement_{};
  LONG_PTR saved_style_ = 0;
  LONG_PTR saved_ex_style_ = 0;
  DEVMODEW saved_dev_mode_{};
  std::wstring fullscreen_device_name_;
  RECT fullscreen_monitor_rect_{};
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
