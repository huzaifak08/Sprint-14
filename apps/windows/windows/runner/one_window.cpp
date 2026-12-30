#include "one_window.h"

namespace {

constexpr wchar_t kWindowClass[] = L"FLUTTER_RUNNER_WIN32_WINDOW";  // win32_window.cpp

}  // namespace

UINT ShowYourselfMessage() {
  static const UINT message = ::RegisterWindowMessageW(L"Digital Munshi: show yourself");
  return message;
}

bool ShowOpenWindow(const wchar_t* title) {
  // Kept until the process ends. Says that the app is running, also while it
  // has no window yet.
  ::CreateMutexW(nullptr, FALSE, L"Digital Munshi is open");
  const bool running = ::GetLastError() == ERROR_ALREADY_EXISTS;
  HWND window = ::FindWindowW(kWindowClass, title);
  for (int i = 0; running && !window && i < 50; i++) {
    ::Sleep(100);
    window = ::FindWindowW(kWindowClass, title);
  }
  if (!window) return false;

  DWORD process = 0;
  ::GetWindowThreadProcessId(window, &process);
  ::AllowSetForegroundWindow(process);
  DWORD_PTR shown = 0;
  // If that one hangs, a new window is better than nothing.
  return ::SendMessageTimeoutW(window, ShowYourselfMessage(), 0, 0,
                               SMTO_ABORTIFHUNG, 5000, &shown) &&
         shown;
}
