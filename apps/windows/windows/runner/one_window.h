#ifndef RUNNER_ONE_WINDOW_H_
#define RUNNER_ONE_WINDOW_H_

#include <windows.h>

// Brings an open Digital Munshi to the front. Returns false if there is none,
// and then this process is the one that the next ones find.
bool ShowOpenWindow(const wchar_t* title);

// The message that ShowOpenWindow sends to the open window.
UINT ShowYourselfMessage();

#endif  // RUNNER_ONE_WINDOW_H_
