#include "window_state.h"

namespace {

constexpr const wchar_t kKeyPath[] = L"Software\\fast-downloader\\Window";
constexpr DWORD kMinWidth = 480;
constexpr DWORD kMinHeight = 360;

bool ReadDword(HKEY key, const wchar_t* name, DWORD* value) {
  DWORD type = 0;
  DWORD size = sizeof(DWORD);
  return RegQueryValueExW(key, name, nullptr, &type,
                          reinterpret_cast<LPBYTE>(value),
                          &size) == ERROR_SUCCESS &&
         type == REG_DWORD;
}

void WriteDword(HKEY key, const wchar_t* name, DWORD value) {
  RegSetValueExW(key, name, 0, REG_DWORD,
                 reinterpret_cast<const BYTE*>(&value), sizeof(value));
}

}  // namespace

SavedWindowPlacement LoadSavedWindowPlacement() {
  SavedWindowPlacement placement;

  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kKeyPath, 0, KEY_READ, &key) !=
      ERROR_SUCCESS) {
    return placement;
  }

  DWORD x = 0;
  DWORD y = 0;
  DWORD width = 0;
  DWORD height = 0;
  DWORD maximized = 0;
  const bool complete = ReadDword(key, L"X", &x) &&
                        ReadDword(key, L"Y", &y) &&
                        ReadDword(key, L"Width", &width) &&
                        ReadDword(key, L"Height", &height);
  ReadDword(key, L"Maximized", &maximized);
  RegCloseKey(key);

  if (!complete || width < kMinWidth || height < kMinHeight) {
    return placement;
  }

  RECT rect{static_cast<LONG>(x), static_cast<LONG>(y),
            static_cast<LONG>(x + width), static_cast<LONG>(y + height)};
  HMONITOR monitor = MonitorFromRect(&rect, MONITOR_DEFAULTTONULL);
  if (monitor == nullptr) {
    return placement;
  }

  // Require enough of the title area to remain reachable after a monitor or
  // resolution change; otherwise fall back to centering on the main screen.
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (GetMonitorInfoW(monitor, &info)) {
    RECT visible{};
    if (!IntersectRect(&visible, &rect, &info.rcWork) ||
        visible.right - visible.left < 120 ||
        visible.bottom - visible.top < 80) {
      return placement;
    }
  }

  placement.rect = rect;
  placement.maximized = maximized != 0;
  placement.valid = true;
  return placement;
}

void SaveWindowPlacement(HWND hwnd) {
  if (hwnd == nullptr || !IsWindow(hwnd)) {
    return;
  }

  WINDOWPLACEMENT placement{};
  placement.length = sizeof(placement);
  if (!GetWindowPlacement(hwnd, &placement)) {
    return;
  }

  // rcNormalPosition is the restored rectangle, so a maximized or minimized
  // window still records a sensible size for the next launch.
  const RECT rect = placement.rcNormalPosition;
  const DWORD width = static_cast<DWORD>(rect.right - rect.left);
  const DWORD height = static_cast<DWORD>(rect.bottom - rect.top);
  if (width < kMinWidth || height < kMinHeight) {
    return;
  }

  HKEY key = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kKeyPath, 0, nullptr, 0, KEY_WRITE,
                      nullptr, &key, nullptr) != ERROR_SUCCESS) {
    return;
  }

  WriteDword(key, L"X", static_cast<DWORD>(rect.left));
  WriteDword(key, L"Y", static_cast<DWORD>(rect.top));
  WriteDword(key, L"Width", width);
  WriteDword(key, L"Height", height);
  WriteDword(key, L"Maximized",
             placement.showCmd == SW_SHOWMAXIMIZED ? 1u : 0u);
  RegCloseKey(key);
}
