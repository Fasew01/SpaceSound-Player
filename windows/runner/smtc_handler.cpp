#include "smtc_handler.h"

#include <windows.foundation.h>
#include <windows.media.h>
#include <windows.storage.streams.h>
#include <SystemMediaTransportControlsInterop.h>
#include <roapi.h>
#include <winstring.h>
#include <wrl/client.h>
#include <wrl/event.h>
#include <wrl/implements.h>

#include <chrono>

using Microsoft::WRL::ComPtr;

namespace {

// Small RAII wrapper for an HSTRING value.
class HStringRef {
 public:
  explicit HStringRef(const std::wstring& value) {
    if (!value.empty()) {
      WindowsCreateString(value.c_str(), static_cast<UINT32>(value.size()),
                          &value_);
    }
  }
  ~HStringRef() {
    if (value_ != nullptr) {
      WindowsDeleteString(value_);
    }
  }
  HStringRef(const HStringRef&) = delete;
  HStringRef& operator=(const HStringRef&) = delete;
  HSTRING get() const { return value_; }

 private:
  HSTRING value_ = nullptr;
};

template <typename T>
ComPtr<T> GetFactory(const wchar_t* class_name) {
  HStringRef name(class_name);
  ComPtr<T> factory;
  if (name.get() == nullptr) return factory;
  IID iid = __uuidof(T);
  void* raw = nullptr;
  if (SUCCEEDED(RoGetActivationFactory(name.get(), iid, &raw))) {
    factory.Attach(static_cast<T*>(raw));
  }
  return factory;
}

std::wstring Utf8ToWide(const std::string& text) {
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

}  // namespace

struct SmtcHandler::Impl {
  HWND hwnd = nullptr;
  std::function<void(SmtcButton)> on_button;
  ComPtr<ABI::Windows::Media::ISystemMediaTransportControls> controls;
  ComPtr<ABI::Windows::Foundation::ITypedEventHandler<
      ABI::Windows::Media::SystemMediaTransportControls*,
      ABI::Windows::Media::SystemMediaTransportControlsButtonPressedEventArgs*>>
      handler;
  EventRegistrationToken token{};
  bool handler_registered = false;

  HRESULT OnButtonPressed(
      ABI::Windows::Media::ISystemMediaTransportControls* sender,
      ABI::Windows::Media::ISystemMediaTransportControlsButtonPressedEventArgs*
          args) {
    if (args == nullptr) return S_OK;
    auto* args_ptr = reinterpret_cast<
        ABI::Windows::Media::ISystemMediaTransportControlsButtonPressedEventArgs*>(
        args);
    ABI::Windows::Media::SystemMediaTransportControlsButton button;
    if (FAILED(args_ptr->get_Button(&button))) return S_OK;
    switch (button) {
      case ABI::Windows::Media::SystemMediaTransportControlsButton_Play:
        if (on_button) on_button(SmtcButton::kPlay);
        break;
      case ABI::Windows::Media::SystemMediaTransportControlsButton_Pause:
        if (on_button) on_button(SmtcButton::kPause);
        break;
      case ABI::Windows::Media::SystemMediaTransportControlsButton_Stop:
        if (on_button) on_button(SmtcButton::kStop);
        break;
      case ABI::Windows::Media::SystemMediaTransportControlsButton_Next:
        if (on_button) on_button(SmtcButton::kNext);
        break;
      case ABI::Windows::Media::SystemMediaTransportControlsButton_Previous:
        if (on_button) on_button(SmtcButton::kPrevious);
        break;
      default:
        break;
    }
    return S_OK;
  }
};

SmtcHandler::SmtcHandler(HWND hwnd, std::function<void(SmtcButton)> on_button)
    : impl_(std::make_unique<Impl>()) {
  impl_->hwnd = hwnd;
  impl_->on_button = std::move(on_button);
}

SmtcHandler::~SmtcHandler() {
  if (impl_ && impl_->controls && impl_->handler_registered) {
    impl_->controls->remove_ButtonPressed(impl_->token);
    impl_->controls->put_PlaybackStatus(
        ABI::Windows::Media::MediaPlaybackStatus_Closed);
  }
}

bool SmtcHandler::Initialize() {
  if (impl_->controls) return true;
  auto factory =
      GetFactory<ISystemMediaTransportControlsInterop>(
          L"Windows.Media.SystemMediaTransportControls");
  if (!factory) return false;
  ComPtr<ABI::Windows::Media::ISystemMediaTransportControls> controls;
  IID iid = __uuidof(ABI::Windows::Media::ISystemMediaTransportControls);
  void* raw = nullptr;
  if (FAILED(factory->GetForWindow(impl_->hwnd, iid, &raw)) || raw == nullptr) {
    return false;
  }
  controls.Attach(
      static_cast<ABI::Windows::Media::ISystemMediaTransportControls*>(raw));
  impl_->controls = controls;

  // Enable every transport button.
  impl_->controls->put_IsEnabled(TRUE);
  impl_->controls->put_IsPlayEnabled(TRUE);
  impl_->controls->put_IsPauseEnabled(TRUE);
  impl_->controls->put_IsNextEnabled(TRUE);
  impl_->controls->put_IsPreviousEnabled(TRUE);
  impl_->controls->put_IsStopEnabled(TRUE);

  Impl* impl = impl_.get();
  impl_->handler = Microsoft::WRL::Callback<
      ABI::Windows::Foundation::ITypedEventHandler<
          ABI::Windows::Media::SystemMediaTransportControls*,
          ABI::Windows::Media::SystemMediaTransportControlsButtonPressedEventArgs*>>(
      [impl](ABI::Windows::Media::ISystemMediaTransportControls* sender,
             ABI::Windows::Media::ISystemMediaTransportControlsButtonPressedEventArgs*
                 args) -> HRESULT {
        return impl->OnButtonPressed(sender, args);
      });
  if (impl_->handler) {
    if (SUCCEEDED(impl_->controls->add_ButtonPressed(
            impl_->handler.Get(), &impl_->token))) {
      impl_->handler_registered = true;
    }
  }
  impl_->controls->put_PlaybackStatus(
      ABI::Windows::Media::MediaPlaybackStatus_Closed);
  return true;
}

void SmtcHandler::Update(const std::wstring& title, const std::wstring& artist,
                         const std::wstring& album,
                         const std::wstring& artwork_url,
                         const std::string& status, bool can_next,
                         bool can_previous, long long position_ms,
                         long long duration_ms) {
  if (!impl_->controls) return;
  auto* controls = impl_->controls.Get();

  controls->put_IsPlayEnabled(TRUE);
  controls->put_IsPauseEnabled(TRUE);
  controls->put_IsStopEnabled(TRUE);
  controls->put_IsNextEnabled(can_next ? TRUE : FALSE);
  controls->put_IsPreviousEnabled(can_previous ? TRUE : FALSE);

  ABI::Windows::Media::MediaPlaybackStatus playback_status =
      ABI::Windows::Media::MediaPlaybackStatus_Closed;
  if (status == "playing") {
    playback_status = ABI::Windows::Media::MediaPlaybackStatus_Playing;
  } else if (status == "paused") {
    playback_status = ABI::Windows::Media::MediaPlaybackStatus_Paused;
  } else if (status == "stopped") {
    playback_status = ABI::Windows::Media::MediaPlaybackStatus_Stopped;
  }

  ComPtr<ABI::Windows::Media::ISystemMediaTransportControlsDisplayUpdater>
      updater;
  if (SUCCEEDED(controls->get_DisplayUpdater(&updater)) && updater) {
    updater->put_Type(ABI::Windows::Media::MediaPlaybackType_Music);
    ComPtr<ABI::Windows::Media::IMusicDisplayProperties> props;
    if (SUCCEEDED(updater->get_MusicProperties(&props)) && props) {
      HStringRef title_ref(title);
      HStringRef artist_ref(artist);
      HStringRef album_ref(album);
      if (title_ref.get()) props->put_Title(title_ref.get());
      if (artist_ref.get()) props->put_Artist(artist_ref.get());
    }
    if (!artwork_url.empty()) {
      auto uri_factory =
          GetFactory<ABI::Windows::Foundation::IUriRuntimeClassFactory>(
              L"Windows.Foundation.Uri");
      auto stream_factory = GetFactory<
          ABI::Windows::Storage::Streams::IRandomAccessStreamReferenceStatics>(
          L"Windows.Storage.Streams.RandomAccessStreamReference");
      if (uri_factory && stream_factory) {
        HStringRef url_ref(artwork_url);
        ComPtr<ABI::Windows::Foundation::IUriRuntimeClass> uri;
        if (url_ref.get() &&
            SUCCEEDED(uri_factory->CreateUri(url_ref.get(), &uri)) &&
            uri) {
          ComPtr<ABI::Windows::Storage::Streams::IRandomAccessStreamReference>
              thumb;
          if (SUCCEEDED(stream_factory->CreateFromUri(uri.Get(), &thumb)) &&
              thumb) {
            updater->put_Thumbnail(thumb.Get());
          }
        }
      }
    }
    updater->Update();
  }

  controls->put_PlaybackStatus(playback_status);
}
