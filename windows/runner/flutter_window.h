#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <shellapi.h>

#include <memory>
#include <string>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

  // Alberdi: la X no cierra, deja la app en la bandeja (junto al reloj).
  // |start_hidden|: arranca directo en la bandeja (al iniciar Windows).
  // |show_message|: mensaje que manda una segunda copia para que esta se muestre.
  void ConfigureTray(bool start_hidden, UINT show_message, const std::wstring& tooltip);

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Bandeja del sistema.
  void AddTrayIcon();
  void RemoveTrayIcon();
  void ShowFromTray();
  void HideToTray();
  void ShowTrayMenu();
  bool start_hidden_ = false;
  bool quitting_ = false;
  bool tray_added_ = false;
  bool hint_shown_ = false;
  UINT show_message_ = 0;
  UINT taskbar_created_message_ = 0;
  std::wstring tooltip_ = L"Distribuidora Alberdi";
  NOTIFYICONDATAW tray_data_ = {};
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
