#include "flutter_window.h"

#include <commdlg.h>
#include <algorithm>
#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {
constexpr UINT_PTR kFocusTimer = 0x545441;

std::wstring Utf16(const std::string& text) {
  const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                      text.data(), static_cast<int>(text.size()), nullptr, 0);
  if (size == 0) return {};
  std::wstring value(size, L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
                      static_cast<int>(text.size()), value.data(), size);
  return value;
}

std::string Utf8(const std::wstring& text) {
  const int size = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS,
                                       text.data(), static_cast<int>(text.size()), nullptr, 0, nullptr, nullptr);
  if (size == 0) return {};
  std::string value(size, '\0');
  WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text.data(),
                      static_cast<int>(text.size()), value.data(), size, nullptr, nullptr);
  return value;
}

std::wstring ChooseExecutable(HWND owner) {
  std::wstring file(32768, L'\0');
  OPENFILENAMEW config{};
  config.lStructSize = sizeof(config);
  config.hwndOwner = owner;
  config.lpstrFilter = L"Applications (*.exe)\0*.exe\0";
  config.lpstrFile = file.data();
  config.nMaxFile = static_cast<DWORD>(file.size());
  config.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;
  if (!GetOpenFileNameW(&config)) return {};
  file.resize(std::char_traits<wchar_t>::length(file.c_str()));
  return file;
}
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
  scheduler_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "tta/scheduler",
      &flutter::StandardMethodCodec::GetInstance());
  scheduler_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    using Value = flutter::EncodableValue;
    if (call.method_name() == "chooseBlockedExecutable") {
      const auto path = ChooseExecutable(GetHandle());
      if (path.empty()) {
        result->Success();
      } else {
        result->Success(Value(Utf8(path)));
      }
      return;
    }
    if (call.method_name() != "applyFocusBlock") {
      result->NotImplemented();
      return;
    }
    const auto* map = std::get_if<flutter::EncodableMap>(call.arguments());
    if (map == nullptr || map->count(Value("apps")) == 0 ||
        map->count(Value("blocked")) == 0) {
      result->Error("invalid_focus_settings");
      return;
    }
    const auto* apps = std::get_if<flutter::EncodableList>(&map->at(Value("apps")));
    const auto* blocked = std::get_if<bool>(&map->at(Value("blocked")));
    if (apps == nullptr || blocked == nullptr) {
      result->Error("invalid_focus_settings");
      return;
    }
    blocked_executables_.clear();
    KillTimer(GetHandle(), kFocusTimer);
    if (*blocked) {
      for (const auto& app : *apps) {
        if (const auto* path = std::get_if<std::string>(&app)) {
          blocked_executables_.push_back(Utf16(*path));
        }
      }
      if (!blocked_executables_.empty()) {
        SetTimer(GetHandle(), kFocusTimer, 250, nullptr);
        CheckBlockedWindow();
      }
    }
    result->Success();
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

void FlutterWindow::OnDestroy() {
  KillTimer(GetHandle(), kFocusTimer);
  scheduler_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::CheckBlockedWindow() {
  const HWND foreground = GetForegroundWindow();
  if (!foreground || foreground == GetShellWindow() || IsIconic(foreground)) return;
  DWORD pid = 0;
  GetWindowThreadProcessId(foreground, &pid);
  if (pid == 0 || pid == GetCurrentProcessId()) return;
  const HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return;
  std::wstring path(32768, L'\0');
  DWORD length = static_cast<DWORD>(path.size());
  const bool found = QueryFullProcessImageNameW(process, 0, path.data(), &length) != 0;
  CloseHandle(process);
  if (!found) return;
  const bool blocked = std::any_of(blocked_executables_.begin(), blocked_executables_.end(),
      [&path, length](const auto& app) {
        return CompareStringOrdinal(app.data(), static_cast<int>(app.size()),
                                    path.data(), static_cast<int>(length), TRUE) == CSTR_EQUAL;
      });
  if (!blocked || !ShowWindowAsync(foreground, SW_FORCEMINIMIZE)) return;
  const auto now = GetTickCount64();
  if (scheduler_channel_ && (last_block_notice_ == 0 || now - last_block_notice_ >= 5000)) {
    last_block_notice_ = now;
    scheduler_channel_->InvokeMethod("appBlocked", nullptr);
  }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_TIMER && wparam == kFocusTimer) {
    CheckBlockedWindow();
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
    case WM_POWERBROADCAST:
      if (scheduler_channel_ && (wparam == PBT_APMRESUMEAUTOMATIC || wparam == PBT_APMRESUMESUSPEND)) {
        scheduler_channel_->InvokeMethod("resumed", std::make_unique<flutter::EncodableValue>());
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
