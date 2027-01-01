#include "flutter_window.h"

#include <objbase.h>
#include <shlobj.h>
#include <wincodec.h>
#include <windows.h>
#include <wrl/client.h>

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

std::wstring Utf8ToWide(const std::string& s) {
  if (s.empty()) return std::wstring();
  const int len = MultiByteToWideChar(CP_UTF8, 0, s.data(),
                                      static_cast<int>(s.size()), nullptr, 0);
  if (len <= 0) return std::wstring();
  std::wstring out(static_cast<size_t>(len), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                      out.data(), len);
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

// Decode PNG bytes into a 32-bit BGRA DIB and put it on the Windows
// clipboard (CF_DIB), so it can be pasted into chat or document apps.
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

  // Native desktop capabilities: share image via clipboard / save image to
  // Pictures/<app folder>.
  native_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "shixue/native",
          &flutter::StandardMethodCodec::GetInstance());
  native_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) { HandleNativeMethod(call, std::move(result)); });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (native_channel_) {
    native_channel_->SetMethodCallHandler(nullptr);
    native_channel_.reset();
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }
  Win32Window::OnDestroy();
}

void FlutterWindow::HandleNativeMethod(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  if (method != "shareImage" && method != "saveImage") {
    result->NotImplemented();
    return;
  }
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
  if (args == nullptr) {
    result->Success(flutter::EncodableValue(false));
    return;
  }
  std::vector<uint8_t> bytes;
  const auto bit = args->find(flutter::EncodableValue("bytes"));
  if (bit != args->end()) {
    if (const auto* v = std::get_if<std::vector<uint8_t>>(&bit->second)) {
      bytes = *v;
    }
  }
  if (bytes.empty()) {
    result->Success(flutter::EncodableValue(false));
    return;
  }
  std::string name_utf8;
  const auto nit = args->find(flutter::EncodableValue("name"));
  if (nit != args->end()) {
    if (const auto* v = std::get_if<std::string>(&nit->second)) {
      name_utf8 = *v;
    }
  }
  const std::wstring name = SanitizeFileName(Utf8ToWide(name_utf8));

  if (method == "saveImage") {
    std::wstring base = EnvValue(L"USERPROFILE");
    if (base.empty()) base = TempDirectory();
    if (base.empty()) {
      result->Success(flutter::EncodableValue(false));
      return;
    }
    const std::wstring dir = base + L"\\Pictures\\" + kAppFolder;
    const bool ok =
        EnsureDirectory(dir) && WriteBytes(dir + L"\\" + name, bytes);
    result->Success(flutter::EncodableValue(ok));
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
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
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
