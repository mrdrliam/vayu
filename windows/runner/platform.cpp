#include <windows.h>
#include <commdlg.h>
#include <shlobj.h>
#include <wincrypt.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <filesystem>
#include <fstream>
#include <memory>
#include <string>
#include <vector>

namespace {
using Value = flutter::EncodableValue;
using Result = flutter::MethodResult<Value>;
using Bytes = std::vector<uint8_t>;
namespace fs = std::filesystem;

bool Read(const fs::path& path, Bytes& data, std::streamoff limit) {
  std::ifstream input(path, std::ios::binary | std::ios::ate);
  if (!input) return false;
  const std::streamoff size = input.tellg();
  if (size < 1 || size > limit) return false;
  data.resize(static_cast<size_t>(size));
  input.seekg(0);
  return bool(input.read(reinterpret_cast<char*>(data.data()), size));
}

bool Vault(const std::string* json, std::string& clear) {
  PWSTR dir = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &dir))) return false;
  const fs::path root = fs::path(dir) / L"Vayu";
  CoTaskMemFree(dir);
  std::error_code ec;
  fs::create_directories(root, ec);
  if (ec) return false;
  const fs::path file = root / L"profiles.dpapi";
  DATA_BLOB input{}, output{};
  if (json) {
    input.cbData = static_cast<DWORD>(json->size());
    input.pbData = reinterpret_cast<BYTE*>(const_cast<char*>(json->data()));
    if (!CryptProtectData(&input, L"Vayu", nullptr, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, &output)) return false;
    const fs::path staged = root / L"profiles.new";
    std::ofstream stream(staged, std::ios::binary | std::ios::trunc);
    stream.write(reinterpret_cast<const char*>(output.pbData), output.cbData);
    LocalFree(output.pbData);
    stream.close();
    return stream.good() && MoveFileExW(staged.c_str(), file.c_str(),
                                         MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH);
  }
  if (!fs::exists(file, ec)) return !ec;
  Bytes encrypted;
  if (!Read(file, encrypted, 64 * 1024 * 1024)) return false;
  input.cbData = static_cast<DWORD>(encrypted.size());
  input.pbData = encrypted.data();
  if (!CryptUnprotectData(&input, nullptr, nullptr, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, &output)) return false;
  clear.assign(reinterpret_cast<const char*>(output.pbData), output.cbData);
  SecureZeroMemory(output.pbData, output.cbData);
  LocalFree(output.pbData);
  return true;
}
}  // namespace

void RegisterVayu(flutter::BinaryMessenger* messenger, HWND window) {
  flutter::MethodChannel<Value> channel(messenger, "vayu/native",
                                         &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler([window](const flutter::MethodCall<Value>& call,
                                       std::unique_ptr<Result> result) {
    if (call.method_name() == "pick") {
      wchar_t path[32768] = {};
      OPENFILENAMEW picker{};
      picker.lStructSize = sizeof(picker);
      picker.hwndOwner = window;
      picker.lpstrFile = path;
      picker.nMaxFile = 32768;
      picker.lpstrFilter = L"QR images\0*.png;*.jpg;*.jpeg;*.webp\0\0";
      picker.Flags = OFN_FILEMUSTEXIST | OFN_NOCHANGEDIR;
      if (!GetOpenFileNameW(&picker)) return result->Success();
      Bytes data;
      if (!Read(path, data, 10000000)) return result->Error("pick");
      return result->Success(Value(data));
    }
    const bool saving = call.method_name() == "save";
    if (!saving && call.method_name() != "load") return result->NotImplemented();
    const auto json = saving ? std::get_if<std::string>(call.arguments()) : nullptr;
    std::string clear;
    if ((saving && !json) || !Vault(json, clear)) return result->Error("vault");
    result->Success(Value(clear));
  });
}
