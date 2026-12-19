// SPDX-License-Identifier: MIT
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
#elif !defined(__EMSCRIPTEN__) && !defined(SNAKEHEAD_MCU)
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

// A library the program was built against and cannot find is the host's side of the contract
// (SPEC 4.4): host_contract (status 1 stand-alone). fatal() may jump to a host entry, past the
// frames under it, so no std::string may be alive there: open() keeps the path and the reason in
// fixed buffers of its own (try_open's strings have ended).
[[noreturn]] void cannot_load(const char* path, const char* key, const char* why)
{
    char text[4096 + 512];
    std::snprintf(text, sizeof text, "snakehead.ffi: the library '%s' (%s) could not be loaded: %s", key, path, why);
    fatal(Fatal::host_contract, text);
}

// Where try_open writes the path it tried and why it failed.
struct LoadError {
    char path[4096];
    char why[256];
};
void keep_error(LoadError& e, const std::string& path, const char* why)
{
    std::snprintf(e.path, sizeof e.path, "%s", path.c_str());
    std::snprintf(e.why, sizeof e.why, "%s", why);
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

namespace {

void* try_open(const char* name, bool beside, LoadError& error)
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
        keep_error(error, full, ("Windows error " + std::to_string(GetLastError())).c_str());
    return reinterpret_cast<void*>(h);
}

}  // namespace

void* open(const char* name, const char* key, bool beside)
{
    LoadError error;
    void* h = try_open(name, beside, error);
    if (h == nullptr)
        cannot_load(error.path, key, error.why);
    return h;
}

void* symbol(void* library, const char* name)
{
    return reinterpret_cast<void*>(GetProcAddress(reinterpret_cast<HMODULE>(library), name));
}

#elif defined(__EMSCRIPTEN__) || defined(SNAKEHEAD_MCU)   // (linked statically, as a microcontroller program is)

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

namespace {

void* try_open(const char* name, bool beside, LoadError& error)
{
    const std::string full = full_path(name, beside);
    void* h = dlopen(full.c_str(), RTLD_NOW | RTLD_LOCAL);
    if (h == nullptr) {
        const char* why = dlerror();
        keep_error(error, full, why != nullptr ? why : "dlopen failed");
    }
    return h;
}

}  // namespace

void* open(const char* name, const char* key, bool beside)
{
    LoadError error;
    void* h = try_open(name, beside, error);
    if (h == nullptr)
        cannot_load(error.path, key, error.why);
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

void too_big()
{
    static const char text[] = "int too big to convert";
    snakehead_host_fault("OverflowError", text, sizeof text - 1);
}

void result_overflow()
{
    static const char text[] = "a C result past 2**63 - 1 does not fit in an int (ints past 64 bits:)";
    snakehead_host_fault("OverflowError", text, sizeof text - 1);
}

}  // namespace snakehead::ffi
