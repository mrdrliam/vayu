// The GUI owns the writer end of stdin. On disconnect or GUI exit this
// process shuts Xray down, including automatic TUN routes. No config files.
#include <iostream>
#include <string>
#ifdef _WIN32
#include <windows.h>
#include <shlobj.h>
#else
#include <dlfcn.h>
#include <unistd.h>
#include <fstream>
#endif

namespace {
bool can_open_tun() {
#ifdef _WIN32
  return IsUserAnAdmin() != FALSE;
#else
  std::ifstream status("/proc/self/status");
  std::string key;
  while (status >> key) {
    if (key == "CapEff:") {
      unsigned long long mask = 0;
      status >> std::hex >> mask;
      return (mask & (1ull << 12)) != 0 && access("/dev/net/tun", R_OK | W_OK) == 0;
    }
    std::getline(status, key);
  }
  return false;
#endif
}
}  // namespace

int main() {
  using Invoke = char* (*)(char*);
  using Free = void (*)(char*);
#ifdef _WIN32
  SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
  auto lib = LoadLibraryExW(L"libXray.dll", nullptr,
      LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!lib) return 2;
  auto invoke = reinterpret_cast<Invoke>(GetProcAddress(lib, "CGoInvoke"));
  auto release = reinterpret_cast<Free>(GetProcAddress(lib, "CGoFree"));
#else
  char path[4096];
  const auto size = readlink("/proc/self/exe", path, sizeof(path) - 1);
  if (size < 1) return 2;
  const std::string file(path, static_cast<size_t>(size));
  const auto library = file.substr(0, file.rfind('/')) + "/lib/libXray.so";
  auto lib = dlopen(library.c_str(), RTLD_NOW | RTLD_LOCAL);
  if (!lib) return 2;
  auto invoke = reinterpret_cast<Invoke>(dlsym(lib, "CGoInvoke"));
  auto release = reinterpret_cast<Free>(dlsym(lib, "CGoFree"));
#endif
  if (!invoke || !release) return 3;
  std::cout << "VAYU/" << (can_open_tun() ? "tun" : "proxy") << std::endl;
  std::string request;
  while (std::getline(std::cin, request)) {
    if (request.empty() || request.size() > 32u * 1024 * 1024) break;
    char* response = invoke(request.data());
    if (!response) break;
    std::cout << "\nVAYU/" << response << std::endl;
    release(response);
  }
  char stop[] = R"({"apiVersion":3,"method":"stopXray","payload":{}})";
  if (char* reply = invoke(stop)) release(reply);
  return 0;
}
