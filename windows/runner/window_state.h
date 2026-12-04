#ifndef RUNNER_WINDOW_STATE_H_
#define RUNNER_WINDOW_STATE_H_

#include <windows.h>

// Last saved window placement, in physical screen pixels.
struct SavedWindowPlacement {
  RECT rect{};
  bool maximized = false;
  bool valid = false;
};

// Loads the window placement saved by a previous run. Returns valid=false on
// first run, corrupt data, or when the saved rectangle is no longer usable
// (for example because the monitor was removed).
SavedWindowPlacement LoadSavedWindowPlacement();

// Saves the current window placement. The normal (restored) rectangle is
// stored even when the window is maximized, together with the maximized flag.
void SaveWindowPlacement(HWND hwnd);

#endif  // RUNNER_WINDOW_STATE_H_
