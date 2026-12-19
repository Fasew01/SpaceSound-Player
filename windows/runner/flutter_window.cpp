#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"

namespace {

constexpr UINT kSmtcButtonMessage = WM_APP + 17;

std::wstring WideFromUtf8(const std::string& text) {
  if (text.empty()) return std::wstring();
  const int size = MultiByteToWideChar(CP_UTF8, 0, text.c_str(),
                                       static_cast<int>(text.size()), nullptr,
                                       0);
  if (size <= 0) return std::wstring();
  std::wstring out(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.c_str(), static_cast<int>(text.size()),
                      out.data(), size);
  return out;
}

std::string StringArg(const flutter::EncodableMap& args, const char* key) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return std::string();
  const auto* value = std::get_if<std::string>(&it->second);
  return value == nullptr ? std::string() : *value;
}

bool BoolArg(const flutter::EncodableMap& args, const char* key,
             bool fallback) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return fallback;
  const auto* value = std::get_if<bool>(&it->second);
  return value == nullptr ? fallback : *value;
}

long long IntArg(const flutter::EncodableMap& args, const char* key) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return 0;
  if (const auto* value = std::get_if<int32_t>(&it->second)) return *value;
  if (const auto* value = std::get_if<int64_t>(&it->second)) return *value;
  return 0;
}

const char* ButtonName(SmtcButton button) {
  switch (button) {
    case SmtcButton::kPlay:
      return "play";
    case SmtcButton::kPause:
      return "pause";
    case SmtcButton::kStop:
      return "stop";
    case SmtcButton::kNext:
      return "next";
    case SmtcButton::kPrevious:
      return "previous";
  }
  return "";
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
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Native Windows media session (SMTC): all media keys and the system volume
  // overlay are routed to SpaceSound while it plays.
  smtc_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "spacesound/smtc",
      &flutter::StandardMethodCodec::GetInstance());
  smtc_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "update") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (args != nullptr) HandleSmtcUpdate(*args);
          result->Success();
          return;
        }
        result->NotImplemented();
      });
  smtc_ = std::make_unique<SmtcHandler>(
      GetHandle(), [this](SmtcButton button) {
        // Button events may arrive on another thread: hop to the UI thread and
        // deliver on the next message loop turn.
        const char* name = ButtonName(button);
        if (name[0] == '\0') return;
        auto* payload = new std::string(name);
        if (!::PostMessage(GetHandle(), kSmtcButtonMessage, 0,
                           reinterpret_cast<LPARAM>(payload))) {
          delete payload;
        }
      });
  smtc_->Initialize();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    HWND hwnd = this->GetHandle();
    ::ShowWindow(hwnd, SW_MAXIMIZE);
    ::SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                       SWP_NOACTIVATE | SWP_FRAMECHANGED);
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  smtc_.reset();
  smtc_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::HandleSmtcUpdate(const flutter::EncodableMap& args) {
  if (!smtc_) return;
  const std::wstring title = WideFromUtf8(StringArg(args, "title"));
  const std::wstring artist = WideFromUtf8(StringArg(args, "artist"));
  const std::wstring album = WideFromUtf8(StringArg(args, "album"));
  const std::wstring artwork = WideFromUtf8(StringArg(args, "artwork"));
  const std::string status = StringArg(args, "status");
  const bool can_next = BoolArg(args, "canNext", true);
  const bool can_previous = BoolArg(args, "canPrevious", true);
  const long long position_ms = IntArg(args, "positionMs");
  const long long duration_ms = IntArg(args, "durationMs");
  smtc_->Update(title, artist, album, artwork, status, can_next, can_previous,
                position_ms, duration_ms);
}

void FlutterWindow::SendSmtcButton(const char* name) {
  if (!smtc_channel_) return;
  smtc_channel_->InvokeMethod(
      "button", std::make_unique<flutter::EncodableValue>(std::string(name)));
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == kSmtcButtonMessage) {
    auto* payload = reinterpret_cast<std::string*>(lparam);
    if (payload != nullptr) {
      SendSmtcButton(payload->c_str());
      delete payload;
    }
    return 0;
  }

  // Frameless chrome must be calculated by our own handler, before the
  // Flutter engine or any plugin sees the message.
  if (message == WM_NCCALCSIZE || message == WM_NCHITTEST ||
      message == WM_GETMINMAXINFO) {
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
