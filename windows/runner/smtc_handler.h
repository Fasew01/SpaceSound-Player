#ifndef RUNNER_SMTC_HANDLER_H_
#define RUNNER_SMTC_HANDLER_H_

#include <windows.h>

#include <functional>
#include <memory>
#include <string>

// Keys the system media session on Windows can send to the app.
enum class SmtcButton { kPlay, kPause, kStop, kNext, kPrevious };

// Owns the WinRT SystemMediaTransportControls session for the window.
//
// The session announces all five transport buttons and makes SpaceSound the
// preferred media app, so hardware media keys and the Windows volume overlay
// reach the player even when the window is in the background.
class SmtcHandler {
 public:
  SmtcHandler(HWND hwnd, std::function<void(SmtcButton)> on_button);
  ~SmtcHandler();

  SmtcHandler(const SmtcHandler&) = delete;
  SmtcHandler& operator=(const SmtcHandler&) = delete;

  bool Initialize();

  // Updates the session metadata and status.
  void Update(const std::wstring& title, const std::wstring& artist,
              const std::wstring& album, const std::wstring& artwork_url,
              const std::string& status, bool can_next, bool can_previous,
              long long position_ms, long long duration_ms);

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

#endif  // RUNNER_SMTC_HANDLER_H_
