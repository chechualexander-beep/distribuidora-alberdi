#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <cwctype>
#include <functional>
#include <string>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Alberdi: una sola copia abierta por carpeta (la de TESTING y la de
  // producción pueden estar abiertas a la vez). Si ya hay una, se la muestra.
  wchar_t exe_path[MAX_PATH * 2] = {0};
  ::GetModuleFileNameW(nullptr, exe_path, MAX_PATH * 2);
  std::wstring path(exe_path);
  for (auto& ch : path) ch = static_cast<wchar_t>(::towlower(ch));
  const std::wstring id = std::to_wstring(std::hash<std::wstring>{}(path));
  const UINT show_message =
      ::RegisterWindowMessageW((L"AlberdiMostrar_" + id).c_str());
  HANDLE single_instance =
      ::CreateMutexW(nullptr, TRUE, (L"Local\\AlberdiUnica_" + id).c_str());
  if (single_instance != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    ::AllowSetForegroundWindow(ASFW_ANY);
    ::PostMessageW(HWND_BROADCAST, show_message, 0, 0);
    ::CloseHandle(single_instance);
    return EXIT_SUCCESS;
  }
  const bool start_hidden =
      command_line != nullptr && std::wstring(command_line).find(L"--bandeja") !=
                                     std::wstring::npos;
  const bool testing = path.find(L"testing") != std::wstring::npos;

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  window.ConfigureTray(start_hidden, show_message,
                       testing ? L"Alberdi TESTING" : L"Distribuidora Alberdi");
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"distribuidora_alberdi", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (single_instance != nullptr) {
    ::ReleaseMutex(single_instance);
    ::CloseHandle(single_instance);
  }
  return EXIT_SUCCESS;
}
