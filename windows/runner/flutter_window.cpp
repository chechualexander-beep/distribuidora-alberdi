#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

#pragma comment(lib, "shell32.lib")

namespace {
constexpr UINT kTrayCallback = WM_APP + 41;
constexpr UINT kTrayId = 1;
constexpr UINT kMenuOpen = 40101;
constexpr UINT kMenuQuit = 40102;
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

void FlutterWindow::ConfigureTray(bool start_hidden, UINT show_message,
                                  const std::wstring& tooltip) {
  start_hidden_ = start_hidden;
  show_message_ = show_message;
  tooltip_ = tooltip;
}

void FlutterWindow::AddTrayIcon() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  tray_data_ = {};
  tray_data_.cbSize = sizeof(NOTIFYICONDATAW);
  tray_data_.hWnd = hwnd;
  tray_data_.uID = kTrayId;
  tray_data_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  tray_data_.uCallbackMessage = kTrayCallback;
  tray_data_.hIcon = static_cast<HICON>(::LoadImageW(
      ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      ::GetSystemMetrics(SM_CXSMICON), ::GetSystemMetrics(SM_CYSMICON), 0));
  wcsncpy_s(tray_data_.szTip, tooltip_.c_str(), _TRUNCATE);
  tray_added_ = ::Shell_NotifyIconW(NIM_ADD, &tray_data_) != FALSE;
}

void FlutterWindow::RemoveTrayIcon() {
  if (tray_added_) {
    ::Shell_NotifyIconW(NIM_DELETE, &tray_data_);
    tray_added_ = false;
  }
  if (tray_data_.hIcon) {
    ::DestroyIcon(tray_data_.hIcon);
    tray_data_.hIcon = nullptr;
  }
}

void FlutterWindow::ShowFromTray() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  } else {
    ::ShowWindow(hwnd, SW_SHOW);
  }
  ::SetForegroundWindow(hwnd);
}

void FlutterWindow::HideToTray() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  if (!tray_added_) AddTrayIcon();
  if (!tray_added_) {
    // Sin bandeja (raro): se minimiza en vez de esconderse, para no perder la ventana.
    ::ShowWindow(hwnd, SW_MINIMIZE);
    return;
  }
  ::ShowWindow(hwnd, SW_HIDE);
  if (!hint_shown_) {
    hint_shown_ = true;
    NOTIFYICONDATAW info = tray_data_;
    info.uFlags = NIF_INFO;
    info.dwInfoFlags = NIIF_INFO;
    wcsncpy_s(info.szInfoTitle, L"Alberdi sigue abierta", _TRUNCATE);
    wcsncpy_s(info.szInfo,
              L"Quedó junto al reloj (bandeja). Para cerrarla del todo: "
              L"clic derecho en el ícono y Salir.",
              _TRUNCATE);
    ::Shell_NotifyIconW(NIM_MODIFY, &info);
  }
}

void FlutterWindow::ShowTrayMenu() {
  HWND hwnd = GetHandle();
  HMENU menu = ::CreatePopupMenu();
  if (!menu) return;
  ::AppendMenuW(menu, MF_STRING, kMenuOpen, L"Abrir Alberdi");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kMenuQuit, L"Salir (cerrar del todo)");
  ::SetMenuDefaultItem(menu, kMenuOpen, FALSE);
  POINT point;
  ::GetCursorPos(&point);
  ::SetForegroundWindow(hwnd);
  const UINT command = ::TrackPopupMenu(
      menu, TPM_RIGHTBUTTON | TPM_RETURNCMD | TPM_NONOTIFY, point.x, point.y,
      0, hwnd, nullptr);
  ::PostMessageW(hwnd, WM_NULL, 0, 0);
  ::DestroyMenu(menu);
  if (command == kMenuOpen) {
    ShowFromTray();
  } else if (command == kMenuQuit) {
    quitting_ = true;
    ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
  }
}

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

  taskbar_created_message_ = ::RegisterWindowMessageW(L"TaskbarCreated");
  AddTrayIcon();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    // Al iniciar Windows arranca escondida en la bandeja.
    if (!start_hidden_) this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  RemoveTrayIcon();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Alberdi: la bandeja va antes que Flutter (Flutter también atiende WM_CLOSE).
  if (message == WM_CLOSE && !quitting_) {
    HideToTray();
    return 0;
  }
  if (message == WM_QUERYENDSESSION || message == WM_ENDSESSION) {
    quitting_ = true;  // Windows se apaga: se cierra de verdad.
  }
  if (show_message_ != 0 && message == show_message_) {
    ShowFromTray();
    return 0;
  }
  if (taskbar_created_message_ != 0 && message == taskbar_created_message_) {
    tray_added_ = false;  // Se reinició el Explorador: hay que volver a poner el ícono.
    if (tray_data_.hIcon) {
      ::DestroyIcon(tray_data_.hIcon);
      tray_data_.hIcon = nullptr;
    }
    AddTrayIcon();
    return 0;
  }
  if (message == kTrayCallback) {
    switch (LOWORD(lparam)) {
      case WM_LBUTTONUP:
      case WM_LBUTTONDBLCLK:
        ShowFromTray();
        break;
      case WM_RBUTTONUP:
      case WM_CONTEXTMENU:
        ShowTrayMenu();
        break;
    }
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
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
