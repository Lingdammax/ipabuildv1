#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <objbase.h>
#include <propidl.h>
#include <propsys.h>
#include <shobjidl.h>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"

namespace {

constexpr const char kDisplayChannelName[] = "chuniport/windows_display";

// Official Windows Shell property key:
// PKEY_EdgeGesture_DisableTouchWhenFullscreen
// {32CE38B2-2C9A-41B1-9BC5-B3784394AA44}, PID 2
constexpr PROPERTYKEY kEdgeGestureDisableTouchWhenFullscreen = {
    {0x32CE38B2,
     0x2C9A,
     0x41B1,
     {0x9B, 0xC5, 0xB3, 0x78, 0x43, 0x94, 0xAA, 0x44}},
    2};

// Tablet PC / Windows touch service property name and flags.
constexpr const wchar_t kTabletPenServicePropName[] =
    L"MicrosoftTabletPenServiceProperty";

constexpr DWORD kTabletDisablePressAndHold = 0x00000001;
constexpr DWORD kTabletDisablePenTapFeedback = 0x00000008;
constexpr DWORD kTabletDisablePenBarrelFeedback = 0x00000010;
constexpr DWORD kTabletDisableTouchSwitch = 0x00008000;
constexpr DWORD kTabletDisableFlicks = 0x00010000;
constexpr DWORD kTabletDisableSmoothScrolling = 0x00080000;
constexpr DWORD kTabletEnableMultiTouchData = 0x01000000;

constexpr DWORD kAntiTouchTabletFlags =
    kTabletDisablePressAndHold | kTabletDisablePenTapFeedback |
    kTabletDisablePenBarrelFeedback | kTabletDisableTouchSwitch |
    kTabletDisableFlicks | kTabletDisableSmoothScrolling |
    kTabletEnableMultiTouchData;

#ifndef WM_TABLET_QUERYSYSTEMGESTURESTATUS
#define WM_TABLET_QUERYSYSTEMGESTURESTATUS (0x02C0 + 12)
#endif

// FEEDBACK_TYPE enum values from WinUser.h (Windows 8+).
// Defined explicitly so older SDK headers never fail to compile.
constexpr DWORD kFeedbackTouchContactVisualization = 1;
constexpr DWORD kFeedbackTouchTap = 7;
constexpr DWORD kFeedbackTouchDoubleTap = 8;
constexpr DWORD kFeedbackTouchPressAndHold = 9;
constexpr DWORD kFeedbackTouchRightTap = 10;
constexpr DWORD kFeedbackGesturePressAndTap = 11;

using SetWindowFeedbackSettingFn = BOOL(WINAPI*)(HWND hwnd, DWORD feedback,
                                                 DWORD dwFlags, UINT32 size,
                                                 const VOID* configuration);

void ApplyEdgeGestureProperty(HWND hwnd, bool disable_edge_gestures) {
  if (!hwnd || !::IsWindow(hwnd)) {
    return;
  }
  IPropertyStore* prop_store = nullptr;
  const HRESULT hr =
      ::SHGetPropertyStoreForWindow(hwnd, IID_PPV_ARGS(&prop_store));
  if (SUCCEEDED(hr) && prop_store != nullptr) {
    PROPVARIANT pv;
    ::PropVariantInit(&pv);
    if (disable_edge_gestures) {
      pv.vt = VT_BOOL;
      pv.boolVal = VARIANT_TRUE;
    } else {
      pv.vt = VT_EMPTY;
    }
    prop_store->SetValue(kEdgeGestureDisableTouchWhenFullscreen, pv);
    prop_store->Commit();
    ::PropVariantClear(&pv);
    prop_store->Release();
  }
}

void ApplyTaskbarFullscreenMark(HWND hwnd, bool is_fullscreen) {
  if (!hwnd || !::IsWindow(hwnd)) {
    return;
  }
  ITaskbarList2* taskbar_list = nullptr;
  const HRESULT hr = ::CoCreateInstance(CLSID_TaskbarList, nullptr,
                                        CLSCTX_INPROC_SERVER,
                                        IID_PPV_ARGS(&taskbar_list));
  if (SUCCEEDED(hr) && taskbar_list != nullptr) {
    if (SUCCEEDED(taskbar_list->HrInit())) {
      taskbar_list->MarkFullscreenWindow(hwnd, is_fullscreen ? TRUE : FALSE);
    }
    taskbar_list->Release();
  }
}

void ApplyTabletPenProperty(HWND hwnd, bool enable_guard) {
  if (!hwnd || !::IsWindow(hwnd)) {
    return;
  }
  if (enable_guard) {
    ::SetPropW(hwnd, kTabletPenServicePropName,
               reinterpret_cast<HANDLE>(
                   static_cast<ULONG_PTR>(kAntiTouchTabletFlags)));
  } else {
    ::RemovePropW(hwnd, kTabletPenServicePropName);
  }
}

void ApplyGestureConfigToWindow(HWND hwnd, bool block_all) {
  if (!hwnd || !::IsWindow(hwnd)) {
    return;
  }
  GESTURECONFIG config{};
  config.dwID = 0;  // GID_ALL (all gesture types).
  if (block_all) {
    config.dwWant = 0;
    config.dwBlock = GC_ALLGESTURES;
  } else {
    config.dwWant = GC_ALLGESTURES;
    config.dwBlock = 0;
  }
  ::SetGestureConfig(hwnd, 0, 1, &config, sizeof(GESTURECONFIG));
}

void ApplyTouchFeedbackSuppression(HWND hwnd, bool suppress_feedback) {
  if (!hwnd || !::IsWindow(hwnd)) {
    return;
  }
  HMODULE user32 = ::GetModuleHandleW(L"user32.dll");
  if (!user32) {
    return;
  }
  auto set_feedback = reinterpret_cast<SetWindowFeedbackSettingFn>(
      ::GetProcAddress(user32, "SetWindowFeedbackSetting"));
  if (set_feedback == nullptr) {
    return;
  }

  constexpr DWORD kFeedbackTypes[] = {
      kFeedbackTouchContactVisualization,
      kFeedbackTouchTap,
      kFeedbackTouchDoubleTap,
      kFeedbackTouchPressAndHold,
      kFeedbackTouchRightTap,
      kFeedbackGesturePressAndTap,
  };

  BOOL disabled_val = FALSE;
  for (DWORD feedback_type : kFeedbackTypes) {
    if (suppress_feedback) {
      set_feedback(hwnd, feedback_type, 0, sizeof(BOOL), &disabled_val);
    } else {
      // Passing nullptr and size 0 restores the system default feedback state.
      set_feedback(hwnd, feedback_type, 0, 0, nullptr);
    }
  }
}

std::optional<bool> ExtractEnabledArg(const flutter::EncodableValue* args) {
  if (args == nullptr) {
    return std::nullopt;
  }
  const auto* map = std::get_if<flutter::EncodableMap>(args);
  if (map == nullptr) {
    return std::nullopt;
  }
  const auto it = map->find(flutter::EncodableValue("enabled"));
  if (it == map->end()) {
    return std::nullopt;
  }
  const auto* value = std::get_if<bool>(&it->second);
  if (value == nullptr) {
    return std::nullopt;
  }
  return *value;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  CleanupDisplayState(GetHandle());
}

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
  RegisterDisplayChannel();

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
  CleanupDisplayState(GetHandle());
  display_channel_.reset();

  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::RegisterDisplayChannel() {
  if (!flutter_controller_ || !flutter_controller_->engine()) {
    return;
  }
  display_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), kDisplayChannelName,
          &flutter::StandardMethodCodec::GetInstance());

  display_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        if (method == "setExclusiveFullscreen") {
          const auto enabled = ExtractEnabledArg(call.arguments());
          if (!enabled.has_value()) {
            result->Error("INVALID_ARGS",
                          "Expected map argument with bool 'enabled'.");
            return;
          }
          const bool current = SetExclusiveFullscreen(*enabled);
          result->Success(flutter::EncodableValue(current));
          return;
        }

        if (method == "setTouchGestureGuard") {
          const auto enabled = ExtractEnabledArg(call.arguments());
          if (!enabled.has_value()) {
            result->Error("INVALID_ARGS",
                          "Expected map argument with bool 'enabled'.");
            return;
          }
          const bool current = SetTouchGestureGuard(*enabled);
          result->Success(flutter::EncodableValue(current));
          return;
        }

        if (method == "getDisplayState") {
          flutter::EncodableMap state;
          state[flutter::EncodableValue("exclusiveFullscreen")] =
              flutter::EncodableValue(exclusive_fullscreen_);
          state[flutter::EncodableValue("touchGesturesBlocked")] =
              flutter::EncodableValue(touch_gesture_guard_enabled_);
          state[flutter::EncodableValue("isWindows")] =
              flutter::EncodableValue(true);
          result->Success(flutter::EncodableValue(state));
          return;
        }

        result->NotImplemented();
      });
}

bool FlutterWindow::SetExclusiveFullscreen(bool enable) {
  HWND hwnd = GetHandle();
  if (!hwnd || !::IsWindow(hwnd)) {
    return exclusive_fullscreen_;
  }

  if (enable == exclusive_fullscreen_) {
    if (enable) {
      SetTouchGestureGuard(true);
    }
    return exclusive_fullscreen_;
  }

  if (enable) {
    if (!has_saved_window_state_) {
      saved_window_placement_ = {};
      saved_window_placement_.length = sizeof(WINDOWPLACEMENT);
      ::GetWindowPlacement(hwnd, &saved_window_placement_);
      saved_style_ = ::GetWindowLongPtrW(hwnd, GWL_STYLE);
      saved_ex_style_ = ::GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
      has_saved_window_state_ = true;
    }

    // Set PKEY_EdgeGesture_DisableTouchWhenFullscreen BEFORE entering
    // fullscreen so Windows Shell / Explorer disables bottom-center Start/
    // Taskbar swipe-up immediately on fullscreen transition.
    ApplyEdgeGestureProperty(hwnd, true);

    HMONITOR monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
    MONITORINFOEXW mi{};
    mi.cbSize = sizeof(MONITORINFOEXW);
    if (!::GetMonitorInfoW(monitor, &mi)) {
      return exclusive_fullscreen_;
    }

    fullscreen_device_name_ = mi.szDevice;
    fullscreen_monitor_rect_ = mi.rcMonitor;

    DEVMODEW current_mode{};
    current_mode.dmSize = sizeof(DEVMODEW);
    if (::EnumDisplaySettingsW(mi.szDevice, ENUM_CURRENT_SETTINGS,
                               &current_mode)) {
      saved_dev_mode_ = current_mode;
      has_saved_dev_mode_ = true;

      DEVMODEW fs_mode = current_mode;
      fs_mode.dmFields = DM_PELSWIDTH | DM_PELSHEIGHT;
      if (fs_mode.dmBitsPerPel > 0) {
        fs_mode.dmFields |= DM_BITSPERPEL;
      }
      if (fs_mode.dmDisplayFrequency > 0) {
        fs_mode.dmFields |= DM_DISPLAYFREQUENCY;
      }
      // Gracefully continue if ChangeDisplaySettingsExW fails (e.g. RDP or
      // headless display adapters).
      const LONG cds_result = ::ChangeDisplaySettingsExW(
          mi.szDevice, &fs_mode, nullptr, CDS_FULLSCREEN, nullptr);
      display_mode_changed_ = (cds_result == DISP_CHANGE_SUCCESSFUL);
    }

    LONG_PTR new_style = saved_style_;
    new_style &= ~static_cast<LONG_PTR>(WS_CAPTION | WS_THICKFRAME |
                                        WS_MINIMIZEBOX | WS_MAXIMIZEBOX |
                                        WS_SYSMENU);
    new_style |= static_cast<LONG_PTR>(WS_POPUP);

    LONG_PTR new_ex_style = saved_ex_style_;
    new_ex_style &= ~static_cast<LONG_PTR>(
        WS_EX_DLGMODALFRAME | WS_EX_WINDOWEDGE | WS_EX_CLIENTEDGE |
        WS_EX_STATICEDGE);
    new_ex_style |= static_cast<LONG_PTR>(WS_EX_TOPMOST);

    ::SetWindowLongPtrW(hwnd, GWL_STYLE, new_style);
    ::SetWindowLongPtrW(hwnd, GWL_EXSTYLE, new_ex_style);

    if (::GetMonitorInfoW(monitor, &mi)) {
      fullscreen_monitor_rect_ = mi.rcMonitor;
    }

    const int width =
        fullscreen_monitor_rect_.right - fullscreen_monitor_rect_.left;
    const int height =
        fullscreen_monitor_rect_.bottom - fullscreen_monitor_rect_.top;

    ::SetWindowPos(hwnd, HWND_TOPMOST, fullscreen_monitor_rect_.left,
                   fullscreen_monitor_rect_.top, width, height,
                   SWP_FRAMECHANGED | SWP_SHOWWINDOW | SWP_NOOWNERZORDER);

    exclusive_fullscreen_ = true;
    // Notify Windows Explorer/Taskbar explicitly that this window is
    // fullscreen (suppressing bottom-center Start/Taskbar swipe-up) and
    // re-assert PKEY_EdgeGesture_DisableTouchWhenFullscreen + touch guards
    // after SetWindowPos.
    ApplyTaskbarFullscreenMark(hwnd, true);
    SetTouchGestureGuard(true);

    if (flutter_controller_) {
      flutter_controller_->ForceRedraw();
    }
    return true;
  }

  // Exiting exclusive fullscreen: restore guards, taskbar mark, display mode,
  // and window chrome.
  ApplyTaskbarFullscreenMark(hwnd, false);
  SetTouchGestureGuard(false);
  RestoreDisplaySettings();

  if (has_saved_window_state_) {
    ::SetWindowLongPtrW(hwnd, GWL_STYLE, saved_style_);
    ::SetWindowLongPtrW(hwnd, GWL_EXSTYLE, saved_ex_style_);
    ::SetWindowPlacement(hwnd, &saved_window_placement_);
    ::SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOOWNERZORDER |
                       SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    has_saved_window_state_ = false;
  } else {
    ::SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOOWNERZORDER |
                       SWP_FRAMECHANGED);
  }

  exclusive_fullscreen_ = false;
  if (flutter_controller_) {
    flutter_controller_->ForceRedraw();
  }
  return false;
}

bool FlutterWindow::SetTouchGestureGuard(bool enable) {
  HWND hwnd = GetHandle();
  if (!hwnd || !::IsWindow(hwnd)) {
    touch_gesture_guard_enabled_ = false;
    return false;
  }
  ApplyTouchGestureGuards(hwnd, enable);
  touch_gesture_guard_enabled_ = enable;
  return touch_gesture_guard_enabled_;
}

void FlutterWindow::ApplyTouchGestureGuards(HWND hwnd, bool enable) {
  if (!hwnd || !::IsWindow(hwnd)) {
    return;
  }
  HWND child_hwnd = GetChildContent();

  // 1. Disable Windows 10/11 swipe-from-edge gestures in fullscreen.
  ApplyEdgeGestureProperty(hwnd, enable);

  // 2. Disable Tablet PC press-and-hold, flicks, touch switch, and ripples.
  ApplyTabletPenProperty(hwnd, enable);
  ApplyTabletPenProperty(child_hwnd, enable);

  // 3. Block all legacy Win32 gestures (pan/zoom/rotate/two-finger tap) on
  //    both the host window and the child FlutterView window.
  ApplyGestureConfigToWindow(hwnd, enable);
  ApplyGestureConfigToWindow(child_hwnd, enable);

  // 4. Suppress Windows touch contact/tap/press-and-hold visual rings.
  ApplyTouchFeedbackSuppression(hwnd, enable);
  ApplyTouchFeedbackSuppression(child_hwnd, enable);
}

void FlutterWindow::RestoreDisplaySettings() {
  if (display_mode_changed_) {
    const wchar_t* device = fullscreen_device_name_.empty()
                                ? nullptr
                                : fullscreen_device_name_.c_str();
    const LONG restored =
        ::ChangeDisplaySettingsExW(device, nullptr, nullptr, 0, nullptr);
    if (restored != DISP_CHANGE_SUCCESSFUL && has_saved_dev_mode_) {
      ::ChangeDisplaySettingsExW(device, &saved_dev_mode_, nullptr, 0, nullptr);
    }
    display_mode_changed_ = false;
  }
  has_saved_dev_mode_ = false;
}

void FlutterWindow::CleanupDisplayState(HWND hwnd) {
  if (hwnd && ::IsWindow(hwnd)) {
    ApplyTaskbarFullscreenMark(hwnd, false);
    ApplyTouchGestureGuards(hwnd, false);
  }
  touch_gesture_guard_enabled_ = false;
  RestoreDisplaySettings();
  exclusive_fullscreen_ = false;
  has_saved_window_state_ = false;
}

void FlutterWindow::HandleWindowActivationChange(HWND hwnd, bool active) {
  if (!exclusive_fullscreen_ || !hwnd || !::IsWindow(hwnd)) {
    return;
  }
  if (!active) {
    // Release HWND_TOPMOST and fullscreen taskbar mark while focus is on
    // another app (Alt+Tab).
    ApplyTaskbarFullscreenMark(hwnd, false);
    ::SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE |
                       SWP_NOOWNERZORDER);
  } else {
    // Re-assert HWND_TOPMOST, Shell fullscreen mark, edge gesture suppression,
    // and touch gesture guards upon returning.
    const int width =
        fullscreen_monitor_rect_.right - fullscreen_monitor_rect_.left;
    const int height =
        fullscreen_monitor_rect_.bottom - fullscreen_monitor_rect_.top;
    if (width > 0 && height > 0) {
      ::SetWindowPos(hwnd, HWND_TOPMOST, fullscreen_monitor_rect_.left,
                     fullscreen_monitor_rect_.top, width, height,
                     SWP_NOACTIVATE | SWP_NOOWNERZORDER | SWP_SHOWWINDOW);
    } else {
      ::SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE |
                         SWP_NOOWNERZORDER);
    }
    ApplyTaskbarFullscreenMark(hwnd, true);
    ApplyEdgeGestureProperty(hwnd, true);
    if (touch_gesture_guard_enabled_) {
      ApplyTouchGestureGuards(hwnd, true);
    }
  }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Intercept tablet gesture queries & legacy gesture messages before default
  // handling whenever touch gesture protection is active.
  if (touch_gesture_guard_enabled_) {
    if (message == WM_TABLET_QUERYSYSTEMGESTURESTATUS) {
      return static_cast<LRESULT>(kAntiTouchTabletFlags);
    }
    if (message == WM_GESTURE) {
      ::CloseGestureInfoHandle(reinterpret_cast<HGESTUREINFO>(lparam));
      return 0;
    }
  }

  // Always clean up fullscreen display mode and window properties while |hwnd|
  // is still valid, before Win32Window::MessageHandler clears window_handle_.
  if (message == WM_DESTROY) {
    CleanupDisplayState(hwnd);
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
    case WM_FONTCHANGE:
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;

    case WM_ACTIVATEAPP:
      HandleWindowActivationChange(hwnd, wparam != FALSE);
      break;

    case WM_ACTIVATE: {
      const bool active = (LOWORD(wparam) != WA_INACTIVE);
      HandleWindowActivationChange(hwnd, active);
      if (!active && exclusive_fullscreen_) {
        // Avoid Win32Window::MessageHandler re-focusing child_content_ on
        // deactivation while Alt+Tabbing out of exclusive fullscreen.
        return 0;
      }
      break;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
