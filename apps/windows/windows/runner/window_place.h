#ifndef RUNNER_WINDOW_PLACE_H_
#define RUNNER_WINDOW_PLACE_H_

#include <windows.h>

// Remembers the window's size and position in the registry, for this user.
void SaveWindowPlace(HWND window);

// Shows the window where it was last time; the first time, maximized.
bool ShowAtSavedPlace(HWND window);

#endif  // RUNNER_WINDOW_PLACE_H_
