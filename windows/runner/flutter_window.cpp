#include "flutter_window.h"

#include <dwmapi.h>
#include <objbase.h>
#include <psapi.h>
#include <shlobj.h>
#include <shobjidl_core.h>
#include <wincodec.h>
#include <windows.h>
#include <wrl/client.h>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"

namespace {

// Keep the app folder name as Unicode escapes so the source encoding never
// affects the Windows path.
constexpr wchar_t kAppFolder[] = L"\u62FE\u5B66AI";
constexpr const wchar_t kWindowStateKey[] = L"Software\\ShixueAI\\Window";

// -1: follow system theme; 0: app light; 1: app dark
int g_app_dark_mode = -1;

// Previous CPU sampling values (for delta percentages)
ULONGLONG g_last_sys_total = 0;
ULONGLONG g_last_sys_idle = 0;
ULONGLONG g_last_proc_total = 0;
ULONGLONG g_last_perf_tick = 0;

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

std::wstring Utf8ToWide(const std::string& s) {
  if (s.empty()) return std::wstring();
  const int len = MultiByteToWideChar(CP_UTF8, 0, s.data(),
                                      static_cast<int>(s.size()), nullptr, 0);
  if (len <= 0) return std::wstring();
  std::wstring out(static_cast<size_t>(len), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(),
                      static_cast<int>(s.size()), out.data(), len);
  return out;
}

std::string WideToUtf8(const std::wstring& s) {
  if (s.empty()) return std::string();
  const int len = WideCharToMultiByte(CP_UTF8, 0, s.data(),
                                      static_cast<int>(s.size()), nullptr, 0,
                                      nullptr, nullptr);
  if (len <= 0) return std::string();
  std::string out(static_cast<size_t>(len), '\0');
  WideCharToMultiByte(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                      out.data(), len, nullptr, nullptr);
  return out;
}

std::wstring EnvValue(const wchar_t* key) {
  wchar_t buf[MAX_PATH];
  const DWORD n = GetEnvironmentVariableW(key, buf, MAX_PATH);
  if (n == 0 || n >= MAX_PATH) return std::wstring();
  return std::wstring(buf, n);
}

std::wstring TempDirectory() {
  wchar_t buf[MAX_PATH];
  const DWORD n = GetTempPathW(MAX_PATH, buf);
  if (n == 0 || n > MAX_PATH) return std::wstring();
  return std::wstring(buf, n);
}

/// App private data directory: %LOCALAPPDATA%\ShixueAI (no longer %TEMP%)
std::wstring AppDataDir() {
  std::wstring base = EnvValue(L"LOCALAPPDATA");
  if (base.empty()) {
    const std::wstring profile = EnvValue(L"USERPROFILE");
    if (!profile.empty()) base = profile + L"\\AppData\\Local";
  }
  if (base.empty()) return std::wstring();
  return base + L"\\" + kAppFolder;
}

std::wstring SanitizeFileName(const std::wstring& name) {
  std::wstring out;
  out.reserve(name.size());
  for (const wchar_t c : name) {
    if (c == L'\\' || c == L'/' || c == L':' || c == L'*' || c == L'?' ||
        c == L'"' || c == L'<' || c == L'>' || c == L'|') {
      out.push_back(L'_');
    } else {
      out.push_back(c);
    }
  }
  if (out.empty()) out = L"share.png";
  if (out.find(L'.') == std::wstring::npos) out += L".png";
  return out;
}

bool EnsureDirectory(const std::wstring& dir) {
  if (dir.empty()) return false;
  const DWORD attr = GetFileAttributesW(dir.c_str());
  if (attr != INVALID_FILE_ATTRIBUTES && (attr & FILE_ATTRIBUTE_DIRECTORY)) {
    return true;
  }
  const int r = SHCreateDirectoryExW(nullptr, dir.c_str(), nullptr);
  return r == ERROR_SUCCESS || r == ERROR_ALREADY_EXISTS ||
         r == ERROR_FILE_EXISTS;
}

bool WriteBytes(const std::wstring& path, const std::vector<uint8_t>& bytes) {
  const HANDLE h = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr,
                               CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  DWORD written = 0;
  BOOL ok = TRUE;
  if (!bytes.empty()) {
    ok = WriteFile(h, bytes.data(), static_cast<DWORD>(bytes.size()), &written,
                   nullptr);
  }
  CloseHandle(h);
  return ok && static_cast<size_t>(written) == bytes.size();
}

bool ReadBytes(const std::wstring& path, std::vector<uint8_t>* out) {
  const HANDLE h = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ,
                               nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL,
                               nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  LARGE_INTEGER size{};
  if (!GetFileSizeEx(h, &size) || size.QuadPart < 0 ||
      size.QuadPart > 512LL * 1024 * 1024) {
    CloseHandle(h);
    return false;
  }
  out->resize(static_cast<size_t>(size.QuadPart));
  DWORD read = 0;
  BOOL ok = TRUE;
  if (!out->empty()) {
    ok = ReadFile(h, out->data(), static_cast<DWORD>(out->size()), &read,
                  nullptr);
  }
  CloseHandle(h);
  return ok && static_cast<size_t>(read) == out->size();
}

/// Remember the last directory used by native file dialogs
std::wstring LoadLastDir() {
  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kWindowStateKey, 0, KEY_READ, &key) !=
      ERROR_SUCCESS) {
    return std::wstring();
  }
  wchar_t buf[MAX_PATH] = {};
  DWORD size = sizeof(buf);
  const LSTATUS r = RegQueryValueExW(key, L"LastDir", nullptr, nullptr,
                                     reinterpret_cast<BYTE*>(buf), &size);
  RegCloseKey(key);
  return r == ERROR_SUCCESS ? std::wstring(buf) : std::wstring();
}

void SaveLastDir(const std::wstring& path) {
  const size_t slash = path.find_last_of(L"\\/");
  if (slash == std::wstring::npos) return;
  const std::wstring dir = path.substr(0, slash);
  if (dir.empty()) return;
  HKEY key = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kWindowStateKey, 0, nullptr, 0,
                      KEY_WRITE, nullptr, &key, nullptr) != ERROR_SUCCESS) {
    return;
  }
  RegSetValueExW(key, L"LastDir", 0, REG_SZ,
                 reinterpret_cast<const BYTE*>(dir.c_str()),
                 static_cast<DWORD>((dir.size() + 1) * sizeof(wchar_t)));
  RegCloseKey(key);
}

/// Native Windows file dialog with extension filters and last-directory memory
bool ShowNativeFileDialog(HWND hwnd, bool save, const std::wstring& title,
                          const std::wstring& suggested_name,
                          const std::vector<COMDLG_FILTERSPEC>& filters,
                          std::wstring* out_path) {
  Microsoft::WRL::ComPtr<IFileDialog> dialog;
  const HRESULT hr = CoCreateInstance(
      save ? CLSID_FileSaveDialog : CLSID_FileOpenDialog, nullptr,
      CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog));
  if (FAILED(hr)) return false;
  if (!filters.empty()) {
    dialog->SetFileTypes(static_cast<UINT>(filters.size()), filters.data());
  }
  if (!title.empty()) dialog->SetTitle(title.c_str());
  DWORD options = FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST;
  if (save) {
    options |= FOS_OVERWRITEPROMPT;
    if (!suggested_name.empty()) {
      dialog->SetFileName(suggested_name.c_str());
    }
  } else {
    options |= FOS_FILEMUSTEXIST;
  }
  dialog->SetOptions(options);
  const std::wstring last_dir = LoadLastDir();
  if (!last_dir.empty()) {
    Microsoft::WRL::ComPtr<IShellItem> folder;
    if (SUCCEEDED(SHCreateItemFromParsingName(last_dir.c_str(), nullptr,
                                              IID_PPV_ARGS(&folder)))) {
      dialog->SetFolder(folder.Get());
    }
  }
  if (FAILED(dialog->Show(hwnd))) return false;
  Microsoft::WRL::ComPtr<IShellItem> result;
  if (FAILED(dialog->GetResult(&result))) return false;
  PWSTR path = nullptr;
  if (FAILED(result->GetDisplayName(SIGDN_FILESYSPATH, &path))) return false;
  *out_path = path;
  CoTaskMemFree(path);
  if (!out_path->empty()) SaveLastDir(*out_path);
  return !out_path->empty();
}

void ApplyTitlebarDark(HWND hwnd, bool dark) {
  BOOL value = dark ? TRUE : FALSE;
  DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &value,
                        sizeof(value));
}

ULONGLONG FileTimeToU64(const FILETIME& ft) {
  return (static_cast<ULONGLONG>(ft.dwHighDateTime) << 32) |
         ft.dwLowDateTime;
}

/// Native Windows CPU/memory sampling, fields aligned with Android perfStats
flutter::EncodableMap SamplePerfStats() {
  flutter::EncodableMap out;
  MEMORYSTATUSEX mem{};
  mem.dwLength = sizeof(mem);
  if (GlobalMemoryStatusEx(&mem)) {
    out[flutter::EncodableValue("totalMem")] =
        flutter::EncodableValue(static_cast<int64_t>(mem.ullTotalPhys));
    out[flutter::EncodableValue("availMem")] =
        flutter::EncodableValue(static_cast<int64_t>(mem.ullAvailPhys));
  }
  PROCESS_MEMORY_COUNTERS_EX pmc{};
  pmc.cb = sizeof(pmc);
  if (K32GetProcessMemoryInfo(
          GetCurrentProcess(),
          reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&pmc), sizeof(pmc))) {
    out[flutter::EncodableValue("appPss")] =
        flutter::EncodableValue(static_cast<int64_t>(pmc.PrivateUsage));
  }

  FILETIME idle{}, kernel{}, user{};
  ULONGLONG sys_total = 0, sys_idle = 0;
  if (GetSystemTimes(&idle, &kernel, &user)) {
    sys_idle = FileTimeToU64(idle);
    sys_total = FileTimeToU64(kernel) + FileTimeToU64(user);
  }
  FILETIME create{}, exit{}, p_kernel{}, p_user{};
  ULONGLONG proc_total = 0;
  if (GetProcessTimes(GetCurrentProcess(), &create, &exit, &p_kernel,
                      &p_user)) {
    proc_total = FileTimeToU64(p_kernel) + FileTimeToU64(p_user);
  }
  const ULONGLONG now = GetTickCount64();
  const ULONGLONG dt_ms = now - g_last_perf_tick;
  if (g_last_perf_tick > 0 && dt_ms >= 50) {
    if (g_last_sys_total > 0 && sys_total > g_last_sys_total) {
      const double d_total = static_cast<double>(sys_total - g_last_sys_total);
      const double d_idle = static_cast<double>(sys_idle - g_last_sys_idle);
      const double pct = ((d_total - d_idle) / d_total) * 100.0;
      out[flutter::EncodableValue("cpuPercent")] =
          flutter::EncodableValue(std::clamp(pct, 0.0, 100.0));
      out[flutter::EncodableValue("cpuEstimated")] =
          flutter::EncodableValue(false);
    }
    if (g_last_proc_total > 0 && proc_total >= g_last_proc_total) {
      SYSTEM_INFO si{};
      GetSystemInfo(&si);
      const int cores = std::max(1, static_cast<int>(si.dwNumberOfProcessors));
      const double d_proc = static_cast<double>(proc_total - g_last_proc_total);
      const double wall_ticks = static_cast<double>(dt_ms) * 10000.0;
      const double pct = (d_proc / wall_ticks / cores) * 100.0;
      out[flutter::EncodableValue("appCpuPercent")] =
          flutter::EncodableValue(std::clamp(pct, 0.0, 100.0));
    }
  }
  g_last_sys_total = sys_total;
  g_last_sys_idle = sys_idle;
  g_last_proc_total = proc_total;
  g_last_perf_tick = now;
  return out;
}

// Decode PNG bytes into a 32-bit BGRA DIB and put it on the Windows
// clipboard (CF_DIB + PNG), so it can be pasted into chat or document apps.
bool CopyPngToClipboard(HWND hwnd, const std::vector<uint8_t>& png) {
  if (png.empty()) return false;
  const HRESULT co = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  const bool co_ok = SUCCEEDED(co);

  bool ok = false;
  Microsoft::WRL::ComPtr<IWICImagingFactory> factory;
  if (SUCCEEDED(CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                  CLSCTX_INPROC_SERVER,
                                  IID_PPV_ARGS(&factory)))) {
    HGLOBAL mem = GlobalAlloc(GMEM_MOVEABLE, png.size());
    if (mem != nullptr) {
      void* ptr = GlobalLock(mem);
      if (ptr != nullptr) {
        std::memcpy(ptr, png.data(), png.size());
        GlobalUnlock(mem);
      }
      Microsoft::WRL::ComPtr<IStream> stream;
      if (ptr != nullptr &&
          SUCCEEDED(CreateStreamOnHGlobal(mem, TRUE, &stream))) {
        Microsoft::WRL::ComPtr<IWICBitmapDecoder> decoder;
        Microsoft::WRL::ComPtr<IWICBitmapFrameDecode> frame;
        Microsoft::WRL::ComPtr<IWICFormatConverter> converter;
        if (SUCCEEDED(factory->CreateDecoderFromStream(
                stream.Get(), nullptr, WICDecodeMetadataCacheOnLoad,
                &decoder)) &&
            SUCCEEDED(decoder->GetFrame(0, &frame)) &&
            SUCCEEDED(factory->CreateFormatConverter(&converter)) &&
            SUCCEEDED(converter->Initialize(
                frame.Get(), GUID_WICPixelFormat32bppBGRA,
                WICBitmapDitherTypeNone, nullptr, 0.0,
                WICBitmapPaletteTypeCustom))) {
          UINT width = 0;
          UINT height = 0;
          converter->GetSize(&width, &height);
          if (width > 0 && height > 0) {
            const UINT stride = width * 4;
            const UINT pixel_size = stride * height;
            std::vector<uint8_t> pixels(pixel_size);
            if (SUCCEEDED(converter->CopyPixels(nullptr, stride, pixel_size,
                                                pixels.data()))) {
              const size_t header_size = sizeof(BITMAPINFOHEADER);
              HGLOBAL dib =
                  GlobalAlloc(GMEM_MOVEABLE, header_size + pixel_size);
              if (dib != nullptr) {
                auto* base = static_cast<uint8_t*>(GlobalLock(dib));
                if (base != nullptr) {
                  auto* bih = reinterpret_cast<BITMAPINFOHEADER*>(base);
                  ZeroMemory(bih, sizeof(BITMAPINFOHEADER));
                  bih->biSize = sizeof(BITMAPINFOHEADER);
                  bih->biWidth = static_cast<LONG>(width);
                  bih->biHeight = static_cast<LONG>(height);
                  bih->biPlanes = 1;
                  bih->biBitCount = 32;
                  bih->biCompression = BI_RGB;
                  bih->biSizeImage = pixel_size;
                  uint8_t* dst = base + header_size;
                  for (UINT y = 0; y < height; ++y) {
                    std::memcpy(
                        dst + static_cast<size_t>(height - 1 - y) * stride,
                        pixels.data() + static_cast<size_t>(y) * stride,
                        stride);
                  }
                  GlobalUnlock(dib);
                  if (OpenClipboard(hwnd)) {
                    EmptyClipboard();
                    if (SetClipboardData(CF_DIB, dib) != nullptr) {
                      ok = true;
                    } else {
                      GlobalFree(dib);
                    }
                    // Also offer PNG format to preserve alpha for modern targets
                    const UINT png_format = RegisterClipboardFormatW(L"PNG");
                    if (png_format != 0) {
                      HGLOBAL png_mem = GlobalAlloc(GMEM_MOVEABLE, png.size());
                      if (png_mem != nullptr) {
                        void* p = GlobalLock(png_mem);
                        if (p != nullptr) {
                          std::memcpy(p, png.data(), png.size());
                          GlobalUnlock(png_mem);
                          if (SetClipboardData(png_format, png_mem) ==
                              nullptr) {
                            GlobalFree(png_mem);
                          } else {
                            ok = true;
                          }
                        } else {
                          GlobalFree(png_mem);
                        }
                      }
                    }
                    CloseClipboard();
                  } else {
                    GlobalFree(dib);
                  }
                } else {
                  GlobalFree(dib);
                }
              }
            }
          }
        }
      } else {
        GlobalFree(mem);
      }
    }
  }
  if (co_ok) CoUninitialize();
  return ok;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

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

  RestoreWindowPlacement();
  if (g_app_dark_mode >= 0) {
    ApplyTitlebarDark(GetHandle(), g_app_dark_mode == 1);
  }

  // Native desktop capabilities: share/save image, native file dialogs,
  // app data directory, window theme and performance stats.
  native_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "shixue/native",
          &flutter::StandardMethodCodec::GetInstance());
  native_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) { HandleNativeMethod(call, std::move(result)); });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    ::ShowWindow(GetHandle(), restored_placement_ ? saved_show_cmd_
                                                  : SW_SHOWNORMAL);
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending for the
  // window to be shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  SaveWindowPlacement();
  if (native_channel_) {
    native_channel_->SetMethodCallHandler(nullptr);
    native_channel_.reset();
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }
  Win32Window::OnDestroy();
}

void FlutterWindow::RestoreWindowPlacement() {
  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kWindowStateKey, 0, KEY_READ, &key) !=
      ERROR_SUCCESS) {
    return;
  }
  WINDOWPLACEMENT wp{};
  wp.length = sizeof(wp);
  DWORD size = sizeof(wp);
  const LSTATUS r = RegQueryValueExW(
      key, L"Placement", nullptr, nullptr, reinterpret_cast<BYTE*>(&wp), &size);
  RegCloseKey(key);
  if (r != ERROR_SUCCESS || wp.length != sizeof(WINDOWPLACEMENT)) return;
  saved_show_cmd_ = wp.showCmd == SW_SHOWMINIMIZED ? SW_SHOWNORMAL : wp.showCmd;
  // Restore hidden, then show with the saved show command on the first frame
  wp.showCmd = SW_HIDE;
  if (SetWindowPlacement(GetHandle(), &wp)) restored_placement_ = true;
}

void FlutterWindow::SaveWindowPlacement() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) return;
  WINDOWPLACEMENT wp{};
  wp.length = sizeof(wp);
  if (!GetWindowPlacement(hwnd, &wp)) return;
  HKEY key = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kWindowStateKey, 0, nullptr, 0,
                      KEY_WRITE, nullptr, &key, nullptr) != ERROR_SUCCESS) {
    return;
  }
  RegSetValueExW(key, L"Placement", 0, REG_BINARY,
                 reinterpret_cast<const BYTE*>(&wp), sizeof(wp));
  RegCloseKey(key);
}

void FlutterWindow::HandleNativeMethod(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  if (method == "filesDir") {
    const std::wstring dir = AppDataDir();
    if (!EnsureDirectory(dir)) {
      result->Success(flutter::EncodableValue(std::string()));
      return;
    }
    result->Success(flutter::EncodableValue(WideToUtf8(dir)));
    return;
  }
  if (method == "setWindowTheme") {
    bool dark = false;
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (args != nullptr) {
      const auto it = args->find(flutter::EncodableValue("dark"));
      if (it != args->end()) {
        if (const auto* v = std::get_if<bool>(&it->second)) dark = *v;
      }
    }
    g_app_dark_mode = dark ? 1 : 0;
    ApplyTitlebarDark(GetHandle(), dark);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "perfStats") {
    result->Success(SamplePerfStats());
    return;
  }
  if (method == "exportFile" || method == "importFile" ||
      method == "pickDocument" || method == "saveImage" ||
      method == "shareImage") {
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    std::vector<uint8_t> bytes;
    std::string name_utf8;
    if (args != nullptr) {
      const auto bit = args->find(flutter::EncodableValue("bytes"));
      if (bit != args->end()) {
        if (const auto* v = std::get_if<std::vector<uint8_t>>(&bit->second)) {
          bytes = *v;
        }
      }
      const auto nit = args->find(flutter::EncodableValue("name"));
      if (nit != args->end()) {
        if (const auto* v = std::get_if<std::string>(&nit->second)) {
          name_utf8 = *v;
        }
      }
    }
    const std::wstring title = Utf8ToWide(name_utf8);
    const std::wstring name = SanitizeFileName(title);

    if (method == "exportFile") {
      std::string content;
      if (args != nullptr) {
        const auto cit = args->find(flutter::EncodableValue("content"));
        if (cit != args->end()) {
          if (const auto* v = std::get_if<std::string>(&cit->second)) {
            content = *v;
          }
        }
      }
      const std::vector<COMDLG_FILTERSPEC> filters = {
          {L"JSON \u5907\u4EFD\u6587\u4EF6", L"*.json"}, {L"\u6240\u6709\u6587\u4EF6", L"*"}};
      std::wstring path;
      if (!ShowNativeFileDialog(GetHandle(), true, L"\u5BFC\u51FA\u5907\u4EFD", name, filters,
                                &path)) {
        result->Success(flutter::EncodableValue());
        return;
      }
      if (path.find(L'.') == std::wstring::npos) path += L".json";
      const std::vector<uint8_t> data(content.begin(), content.end());
      result->Success(flutter::EncodableValue(WriteBytes(path, data)
                                                  ? WideToUtf8(path)
                                                  : std::string()));
      return;
    }
    if (method == "importFile") {
      const std::vector<COMDLG_FILTERSPEC> filters = {
          {L"JSON \u5907\u4EFD\u6587\u4EF6", L"*.json"}, {L"\u6240\u6709\u6587\u4EF6", L"*"}};
      std::wstring path;
      if (!ShowNativeFileDialog(GetHandle(), false, L"\u5BFC\u5165\u5907\u4EFD", L"", filters,
                                &path)) {
        result->Success(flutter::EncodableValue());
        return;
      }
      std::vector<uint8_t> data;
      if (!ReadBytes(path, &data)) {
        result->Success(flutter::EncodableValue());
        return;
      }
      result->Success(flutter::EncodableValue(
          std::string(reinterpret_cast<const char*>(data.data()),
                      data.size())));
      return;
    }
    if (method == "pickDocument") {
      const std::vector<COMDLG_FILTERSPEC> filters = {
          {L"\u5E38\u7528\u6587\u6863",
           L"*.pdf;*.doc;*.docx;*.ppt;*.pptx;*.xls;*.xlsx;*.txt;*.md;*.csv;"
           L"*.rtf;*.epub;*.mobi;*.png;*.jpg;*.jpeg;*.webp;*.bmp;*.gif"},
          {L"\u6240\u6709\u6587\u4EF6", L"*"}};
      std::wstring path;
      if (!ShowNativeFileDialog(GetHandle(), false, L"\u9009\u62E9\u6587\u6863", L"", filters,
                                &path)) {
        result->Success(flutter::EncodableValue());
        return;
      }
      std::vector<uint8_t> data;
      if (!ReadBytes(path, &data) || data.empty()) {
        result->Success(flutter::EncodableValue());
        return;
      }
      const size_t slash = path.find_last_of(L"\\/");
      const std::wstring filename =
          slash == std::wstring::npos ? path : path.substr(slash + 1);
      flutter::EncodableMap out;
      out[flutter::EncodableValue("name")] =
          flutter::EncodableValue(WideToUtf8(filename));
      out[flutter::EncodableValue("bytes")] =
          flutter::EncodableValue(std::move(data));
      result->Success(flutter::EncodableValue(std::move(out)));
      return;
    }
    if (method == "saveImage") {
      if (bytes.empty()) {
        result->Success(flutter::EncodableValue(false));
        return;
      }
      const std::vector<COMDLG_FILTERSPEC> filters = {
          {L"PNG \u56FE\u7247", L"*.png"}, {L"\u6240\u6709\u6587\u4EF6", L"*"}};
      std::wstring path;
      if (!ShowNativeFileDialog(GetHandle(), true, L"\u4FDD\u5B58\u56FE\u7247", name, filters,
                                &path)) {
        result->Success(flutter::EncodableValue(false));
        return;
      }
      if (path.find(L'.') == std::wstring::npos) path += L".png";
      result->Success(flutter::EncodableValue(WriteBytes(path, bytes)));
      return;
    }

    // shareImage: copy the image to the clipboard first; if that fails, fall
    // back to opening the temporary PNG with the default image viewer.
    std::wstring dir = TempDirectory();
    if (!dir.empty()) {
      dir += std::wstring(L"\\") + kAppFolder + L"\\share";
      EnsureDirectory(dir);
    }
    const std::wstring path =
        dir.empty() ? std::wstring() : (dir + L"\\" + name);
    const bool wrote = !path.empty() && WriteBytes(path, bytes);
    if (CopyPngToClipboard(GetHandle(), bytes)) {
      result->Success(flutter::EncodableValue(true));
      return;
    }
    if (wrote) {
      const HINSTANCE h = ShellExecuteW(GetHandle(), L"open", path.c_str(),
                                        nullptr, nullptr, SW_SHOWNORMAL);
      if (reinterpret_cast<INT_PTR>(h) > 32) {
        result->Success(flutter::EncodableValue(true));
        return;
      }
    }
    result->Success(flutter::EncodableValue(false));
    return;
  }
  result->NotImplemented();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Once the app sets its titlebar theme, ignore system theme change events
  if (message == WM_DWMCOLORIZATIONCOLORCHANGED && g_app_dark_mode >= 0) {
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
