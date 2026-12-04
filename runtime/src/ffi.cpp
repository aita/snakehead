// Snakehead runtime, snakehead.ffi's loader (ffi.hpp; tier 1 step 1): the one
// translation unit that sees <windows.h> or <dlfcn.h>, so that generated code never does.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#elif !defined(__EMSCRIPTEN__)
#include <dlfcn.h>
#include <unistd.h>
#endif
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/ffi.hpp"
#endif

// host.h's C API (defined in core.cpp): a fault the caller raises when the wrapper returns
extern "C" void snakehead_host_fault(const char* kind, const char* text, std::size_t size);

namespace snakehead::ffi {

namespace {

[[noreturn]] void cannot_load(const char* path, const char* key, const std::string& why)
{
    std::fprintf(stderr, "fatal: snakehead.ffi: the library '%s' (%s) could not be loaded: %s\n", key, path, why.c_str());
    std::fflush(stderr);
    std::exit(1);
}

// The directory of the executable, with a separator at its end ("" when it is not known).
std::string executable_dir();

std::string full_path(const char* name, bool beside)
{
    return beside ? executable_dir() + name : std::string(name);
}

}  // namespace

#if defined(_WIN32)

namespace {

std::string executable_dir()
{
    std::wstring w(32768, L'\0');
    DWORD n = GetModuleFileNameW(nullptr, w.data(), static_cast<DWORD>(w.size()));
    if (n == 0 || n >= w.size())
        return "";
    w.resize(n);
    std::size_t slash = w.find_last_of(L"\\/");
    w.resize(slash == std::wstring::npos ? 0 : slash + 1);
    int k = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
    std::string out(k > 0 ? static_cast<std::size_t>(k) : 0u, '\0');
    if (k > 0)
        WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()), out.data(), k, nullptr, nullptr);
    return out;
}

}  // namespace

void* open(const char* name, const char* key, bool beside)
{
    const std::string full = full_path(name, beside);
    const char* path = full.c_str();
    // UTF-8 to UTF-16, and backslashes: LoadLibraryEx wants them in a path
    std::string p = path;
    for (char& c : p)
        if (c == '/')
            c = '\\';
    int n = MultiByteToWideChar(CP_UTF8, 0, p.c_str(), -1, nullptr, 0);
    std::wstring w(n > 0 ? static_cast<std::size_t>(n) : 1u, L'\0');
    if (n > 0)
        MultiByteToWideChar(CP_UTF8, 0, p.c_str(), -1, w.data(), n);
    // the safe search, never the current directory or PATH (DLL planting): the executable's
    // directory, System32 and the directories added with AddDllDirectory; for a path, also its
    // directory, for the library's own dependencies, as CPython's ctypes does
    bool is_path = std::strchr(p.c_str(), '\\') != nullptr;
    HMODULE h = LoadLibraryExW(w.c_str(), nullptr,
                               is_path ? (LOAD_LIBRARY_SEARCH_DEFAULT_DIRS | LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR) : LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
    if (h == nullptr)
        cannot_load(path, key, "Windows error " + std::to_string(GetLastError()));
    return reinterpret_cast<void*>(h);
}

void* symbol(void* library, const char* name)
{
    return reinterpret_cast<void*>(GetProcAddress(reinterpret_cast<HMODULE>(library), name));
}

#elif defined(__EMSCRIPTEN__)

namespace {

std::string executable_dir()
{
    return "";
}

}  // namespace

// Not called: a WebAssembly build links every function statically (Ffi.looked_up is false there).
void* open(const char* name, const char* key, bool)
{
    cannot_load(name, key, "no run-time loading in a WebAssembly build");
}

void* symbol(void*, const char*)
{
    return nullptr;
}

#else

namespace {

std::string executable_dir()
{
    std::string exe;
#if defined(__linux__)
    char buf[4096];
    ssize_t n = readlink("/proc/self/exe", buf, sizeof buf - 1);
    if (n > 0)
        exe.assign(buf, static_cast<std::size_t>(n));
#else
    // the runtime is linked into the executable: the object holding this function is it
    Dl_info info;
    if (dladdr(reinterpret_cast<void*>(&executable_dir), &info) != 0 && info.dli_fname != nullptr)
        exe = info.dli_fname;
#endif
    std::size_t slash = exe.find_last_of('/');
    return slash == std::string::npos ? std::string() : exe.substr(0, slash + 1);
}

}  // namespace

void* open(const char* name, const char* key, bool beside)
{
    const std::string full = full_path(name, beside);
    const char* path = full.c_str();
    void* h = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (h == nullptr) {
        const char* why = dlerror();
        cannot_load(path, key, why != nullptr ? why : "dlopen failed");
    }
    return h;
}

void* symbol(void* library, const char* name)
{
    return dlsym(library, name);
}

#endif

void missing(const char* mod, const char* name)
{
    std::string text = std::string("cffi library '") + mod + "' has no function '" + name + "': its libraries do not define it";
    snakehead_host_fault("AttributeError", text.data(), text.size());
}

void overflow(std::int64_t v, int bits, bool is_unsigned)
{
    std::string text = "integer " + std::to_string(v) + " does not fit '" + std::to_string(bits) + (is_unsigned ? "-bit unsigned int'" : "-bit int'");
    snakehead_host_fault("OverflowError", text.data(), text.size());
}

void negative_unsigned()
{
    static const char text[] = "can't convert negative number to unsigned";
    snakehead_host_fault("OverflowError", text, sizeof text - 1);
}

void result_overflow()
{
    static const char text[] = "a C result past 2**63 - 1 does not fit in an int (ints past 64 bits:)";
    snakehead_host_fault("OverflowError", text, sizeof text - 1);
}

}  // namespace snakehead::ffi
