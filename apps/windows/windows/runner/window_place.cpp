#include "window_place.h"

namespace {

// The installer removes this key with the app.
constexpr wchar_t kKey[] = L"Software\\Digital Munshi";
constexpr wchar_t kValue[] = L"Window";

}  // namespace

void SaveWindowPlace(HWND window) {
  WINDOWPLACEMENT place{sizeof(place)};
  if (!::GetWindowPlacement(window, &place)) return;
  if (place.showCmd == SW_SHOWMINIMIZED) {
    // Next time as it was before it was minimized.
    place.showCmd = (place.flags & WPF_RESTORETOMAXIMIZED) ? SW_SHOWMAXIMIZED
                                                           : SW_SHOWNORMAL;
  }
  place.flags = 0;
  ::RegSetKeyValueW(HKEY_CURRENT_USER, kKey, kValue, REG_BINARY, &place,
                    sizeof(place));
}

bool ShowAtSavedPlace(HWND window) {
  WINDOWPLACEMENT place{};
  DWORD size = sizeof(place);
  const bool saved =
      ::RegGetValueW(HKEY_CURRENT_USER, kKey, kValue, RRF_RT_REG_BINARY,
                     nullptr, &place, &size) == ERROR_SUCCESS &&
      size == sizeof(place) && place.length == sizeof(place) &&
      (place.showCmd == SW_SHOWNORMAL || place.showCmd == SW_SHOWMAXIMIZED);
  // On a screen that is gone, nobody would see it.
  if (saved &&
      ::MonitorFromRect(&place.rcNormalPosition, MONITOR_DEFAULTTONULL)) {
    return ::SetWindowPlacement(window, &place);
  }
  return ::ShowWindow(window, SW_SHOWMAXIMIZED);
}
