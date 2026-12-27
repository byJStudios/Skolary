#include "flutter_window.h"
#include "ota_inspection.h"

#include <optional>
#include <mutex>
#include <thread>
#include <cstdint>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"

namespace {
constexpr UINT kOtaInspectionComplete = WM_APP + 0x454;
}

struct OtaInspectionState {
  std::mutex mutex;
  HWND window = nullptr;
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> pending;
  std::optional<std::string> outcome;
  std::unique_ptr<OtaWindowsPrepared> prepared;
  uint64_t attempt = 0;
  bool cancelled = false;
  bool launching = false;
};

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
  caption_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(),
      "jstudios/skolary/windows_caption", &flutter::StandardMethodCodec::GetInstance());
  caption_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& method = call.method_name();
    if (method == "prepareCaption") {
      // Establish the final client rectangle before Dart mounts the first route.
      // Drag and snap hit regions follow once Flutter has laid out its controls.
      result->Success(flutter::EncodableValue(ConfigureCaption(true)));
      return;
    }
    if (method == "sessionFrame") {
      const HWND hwnd = GetHandle();
      if (flutter_controller_ && IsWindowVisible(hwnd) && !IsIconic(hwnd)) {
        flutter_controller_->ForceRedraw();
      }
      result->Success();
      return;
    }
    if (method == "configure") {
      const auto* values = call.arguments()
          ? std::get_if<flutter::EncodableList>(call.arguments()) : nullptr;
      if (!values || values->size() != 10) {
        result->Error("geometry", "Invalid caption geometry");
        return;
      }
      LONG v[8]{};
      for (size_t i = 0; i < 8; ++i) {
        const auto* coordinate = std::get_if<int32_t>(&(*values)[i]);
        if (!coordinate || *coordinate < -100000 || *coordinate > 100000) {
          result->Error("geometry", "Invalid caption coordinate");
          return;
        }
        v[i] = *coordinate;
      }
      const auto* border = std::get_if<int32_t>(&(*values)[8]);
      const auto* dark = std::get_if<int32_t>(&(*values)[9]);
      if (!border || *border < 0 || *border > 0xFFFFFF || !dark || (*dark != 0 && *dark != 1)) {
        result->Error("appearance", "Invalid caption appearance");
        return;
      }
      if (!ConfigureCaption(true, RECT{v[0], v[1], v[2], v[3]},
                       RECT{v[4], v[5], v[6], v[7]}, static_cast<COLORREF>(*border), *dark != 0)) {
        result->Error("frame", "Native caption unavailable");
        return;
      }
      result->Success(flutter::EncodableValue(IsZoomed(GetHandle()) != FALSE));
    } else if (method == "disable") {
      ConfigureCaption(false);
      result->Success();
    } else if (method == "minimize" || method == "maximize" || method == "close") {
      const HWND hwnd = GetHandle();
      if (method == "minimize") ShowWindow(hwnd, SW_MINIMIZE);
      if (method == "maximize") ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
      result->Success();
      if (method == "close") PostMessage(hwnd, WM_CLOSE, 0, 0);
    } else {
      result->NotImplemented();
    }
  });

  product_device_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(),
      "jstudios/skolary/product_device", &flutter::StandardMethodCodec::GetInstance());
  product_device_channel_->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() == "diagnostics") {
      using Value = flutter::EncodableValue;
      flutter::EncodableMap data;
      auto read = [&](const char* key, const wchar_t* path, const wchar_t* field) {
        wchar_t value[81]{};
        DWORD size = sizeof(value);
        if (RegGetValueW(HKEY_LOCAL_MACHINE, path, field, RRF_RT_REG_SZ,
                         nullptr, value, &size) != ERROR_SUCCESS) return;
        std::string label;
        for (auto c : value) {
          if (!c) break;
          if (c < 32 || c > 126) return;
          label.push_back(static_cast<char>(c));
        }
        data[Value(key)] = Value(label);
      };
      read("manufacturer", L"HARDWARE\\DESCRIPTION\\System\\BIOS", L"SystemManufacturer");
      read("cpu", L"HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0", L"ProcessorNameString");
      read("os", L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion", L"CurrentBuildNumber");
      SYSTEM_INFO info{};
      GetNativeSystemInfo(&info);
      switch (info.wProcessorArchitecture) {
        case PROCESSOR_ARCHITECTURE_AMD64: data[Value("architecture")] = Value("x64"); break;
        case PROCESSOR_ARCHITECTURE_ARM64: data[Value("architecture")] = Value("ARM64"); break;
        case PROCESSOR_ARCHITECTURE_INTEL: data[Value("architecture")] = Value("x86"); break;
      }
      MEMORYSTATUSEX memory{};
      memory.dwLength = sizeof(memory);
      if (GlobalMemoryStatusEx(&memory))
        data[Value("ramMiB")] = Value(static_cast<int>(memory.ullTotalPhys / 1048576));
      DISPLAY_DEVICEA display{};
      display.cb = sizeof(display);
      for (DWORD i = 0; EnumDisplayDevicesA(nullptr, i, &display, 0); ++i) {
        if (display.StateFlags & DISPLAY_DEVICE_PRIMARY_DEVICE) {
          data[Value("gpu")] = Value(std::string(display.DeviceString));
          break;
        }
      }
      result->Success(Value(data));
      return;
    }
    if (call.method_name() != "model") {
      result->NotImplemented();
      return;
    }
    // Read only the SMBIOS system product model, not the computer name,
    // UUID, serial, user name or any other hardware identifier.
    wchar_t model[81]{};
    DWORD bytes = sizeof(model);
    std::string label;
    if (RegGetValueW(HKEY_LOCAL_MACHINE, L"HARDWARE\\DESCRIPTION\\System\\BIOS",
                     L"SystemProductName", RRF_RT_REG_SZ, nullptr, model, &bytes) == ERROR_SUCCESS) {
      for (wchar_t c : model) {
        if (c == 0) break;
        if (!((c >= L'A' && c <= L'Z') || (c >= L'a' && c <= L'z') ||
              (c >= L'0' && c <= L'9') || c == L' ' || c == L'.' ||
              c == L'_' || c == L'(' || c == L')' || c == L'+' ||
              c == L'/' || c == L'-')) { label.clear(); break; }
        label.push_back(static_cast<char>(c));
      }
    }
    result->Success(flutter::EncodableValue(label.empty() ? std::string("Windows-PC") : label));
  });

  ota_inspection_state_ = std::make_shared<OtaInspectionState>();
  ota_inspection_state_->window = GetHandle();
  ota_inspection_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(),
      "jstudios/skolary/ota_inspection", &flutter::StandardMethodCodec::GetInstance());
  ota_inspection_channel_->SetMethodCallHandler([state = ota_inspection_state_](const auto& call, auto result) {
    const auto method = call.method_name();
    bool prepare = false;
#ifdef SKOLARY_WINDOWS_OTA_HANDOFF
    if (method == "cancelWindowsInstall") {
      std::lock_guard<std::mutex> lock(state->mutex);
      if (state->launching) {
        result->Success(flutter::EncodableValue(false));
        return;
      }
      state->cancelled = true;
      state->prepared.reset();
      result->Success(flutter::EncodableValue(true));
      return;
    }
    if (method == "launchWindowsInstall") {
      const auto* token = call.arguments()
          ? std::get_if<std::string>(call.arguments()) : nullptr;
      std::unique_ptr<OtaWindowsPrepared> installer;
      HWND owner = nullptr;
      {
        std::lock_guard<std::mutex> lock(state->mutex);
        if (!token || *token != std::to_string(state->attempt) ||
            !state->prepared || state->cancelled || state->pending ||
            state->launching || !state->window) {
          result->Success(flutter::EncodableValue(std::string("notReady")));
          return;
        }
        owner = state->window;
        installer = std::move(state->prepared);
        state->launching = true;
      }
      std::string status = "failed";
      try { status = installer->Launch(owner); } catch (...) {}
      installer.reset();
      {
        std::lock_guard<std::mutex> lock(state->mutex);
        state->launching = status == "launched";
        if (!state->window) return;
      }
      result->Success(flutter::EncodableValue(status));
      // The setup still requires its own normal user confirmation. Closing
      // the drained workspace is NOT a sign-out or a claim of installation.
      if (status == "launched") PostMessageW(owner, WM_CLOSE, 0, 0);
      return;
    }
    prepare = method == "prepareWindowsInstall";
#endif
    if (method != "inspectWindows" && !prepare) {
      result->NotImplemented();
      return;
    }
    const auto* args = call.arguments()
        ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
    if (!args) { result->Success(flutter::EncodableValue("invalid")); return; }
    auto string = [&](const char* key) -> std::string {
      auto it = args->find(flutter::EncodableValue(key));
      if (it == args->end()) return {};
      const auto* value = std::get_if<std::string>(&it->second);
      return value ? *value : std::string();
    };
    auto number = [&](const char* key) -> int64_t {
      auto it = args->find(flutter::EncodableValue(key));
      if (it == args->end()) return -1;
      if (const auto* n = std::get_if<int32_t>(&it->second)) return *n;
      if (const auto* n = std::get_if<int64_t>(&it->second)) return *n;
      return -1;
    };
    auto wide = [](const std::string& value) -> std::wstring {
      if (value.empty() || value.size() > 32767 ||
          value.find('\0') != std::string::npos) return {};
      int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(),
          static_cast<int>(value.size()), nullptr, 0);
      if (count <= 0) return {};
      std::wstring converted(static_cast<size_t>(count), L'\0');
      if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(),
          static_cast<int>(value.size()), converted.data(), count) != count) return {};
      return converted;
    };
    auto major = number("major"), minor = number("minor"), patch = number("patch");
    auto build = number("build"), installed = number("installedBuild");
    if (major < 0 || minor < 0 || patch < 0 || installed < 1 ||
        build <= installed || (prepare && installed != FLUTTER_VERSION_BUILD) ||
        major > 65535 || minor > 65535 ||
        patch > 65535 || build > 65535) {
      result->Success(flutter::EncodableValue("invalid")); return;
    }
    const auto path = wide(string("path"));
    const auto sha256 = string("sha256");
    const auto bytes = number("bytes");
    const auto publisher = wide(string("publisherSha256"));
    {
      std::lock_guard<std::mutex> lock(state->mutex);
      if (!state->window || state->pending || state->prepared || state->launching) {
        result->Success(flutter::EncodableValue(std::string("busy")));
        return;
      }
      state->pending = std::move(result);
      state->cancelled = false;
      if (prepare) ++state->attempt;
    }
    try {
      std::thread([state, path, sha256, bytes, publisher, major, minor, patch, build, prepare] {
        std::unique_ptr<OtaWindowsPrepared> installer;
        const auto status = prepare
            ? PrepareOtaWindowsInstaller(path, sha256, bytes, publisher,
                static_cast<unsigned int>(major), static_cast<unsigned int>(minor),
                static_cast<unsigned int>(patch), static_cast<unsigned int>(build), installer)
            : InspectOtaWindowsFile(path, sha256, bytes, publisher,
                static_cast<unsigned int>(major), static_cast<unsigned int>(minor),
                static_cast<unsigned int>(patch), static_cast<unsigned int>(build));
        std::lock_guard<std::mutex> lock(state->mutex);
        if (!state->window) return;
        if (prepare && state->cancelled) {
          state->outcome = "cancelled";
        } else if (prepare && installer && status == "compatible") {
          state->prepared = std::move(installer);
          state->outcome = "prepared:" + std::to_string(state->attempt);
        } else {
          state->outcome = status;
        }
        PostMessageW(state->window, kOtaInspectionComplete, 0, 0);
      }).detach();
    } catch (...) {
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> pending;
      {
        std::lock_guard<std::mutex> lock(state->mutex);
        pending = std::move(state->pending);
      }
      if (pending) pending->Success(flutter::EncodableValue(std::string("unavailable")));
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
  if (ota_inspection_state_) {
    std::lock_guard<std::mutex> lock(ota_inspection_state_->mutex);
    ota_inspection_state_->window = nullptr;
    ota_inspection_state_->pending.reset();
    ota_inspection_state_->outcome.reset();
    ota_inspection_state_->prepared.reset();
    ota_inspection_state_->cancelled = true;
  }
  ota_inspection_channel_.reset();
  ota_inspection_state_.reset();
  product_device_channel_.reset();
  caption_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == kOtaInspectionComplete && ota_inspection_state_) {
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> pending;
    std::optional<std::string> outcome;
    {
      std::lock_guard<std::mutex> lock(ota_inspection_state_->mutex);
      outcome = std::move(ota_inspection_state_->outcome);
      ota_inspection_state_->outcome.reset();
      if (outcome && ota_inspection_state_->cancelled &&
          outcome->rfind("prepared:", 0) == 0) {
        outcome = "cancelled";
      }
      if (outcome) pending = std::move(ota_inspection_state_->pending);
    }
    if (pending && outcome) pending->Success(flutter::EncodableValue(*outcome));
    return 0;
  }
  // Window chrome must be handled before the engine's default processing.
  if (message == WM_GETMINMAXINFO || message == WM_NCCALCSIZE ||
      message == WM_NCHITTEST ||
      message == WM_NCRBUTTONUP || message == WM_NCACTIVATE) {
    return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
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
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
