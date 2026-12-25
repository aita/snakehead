// SPDX-License-Identifier: MIT
// Snakehead runtime: where a program that was moved finds the files laid beside it, for __file__
// (docs/design/build-kinds.md, section 7; compiler/ocaml/src/syntax/place.ml).
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <cstdlib>
#include <string>
#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#elif defined(__EMSCRIPTEN__)
#include <emscripten.h>
#elif !defined(SNAKEHEAD_MCU)
#include <sys/stat.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <mach-o/dyld.h>
#endif
#endif

#include "snakehead/modules.hpp"
#endif

#if defined(__EMSCRIPTEN__)
// The directory of the program's .js under node, with a / at its end, into [out] where it fits; its bytes.
// 0 where there is none (a browser: the files of Emscripten's own file system, from its root)
EM_JS(int, snakehead_wasm_place, (char* out, int size), {
    if (typeof __filename === "undefined")
        return 0;
    var dir = __filename.replace(/[^\\/]*$/, "");
    if (size > 0)
        stringToUTF8(dir, out, size);
    return lengthBytesUTF8(dir);
});
#endif

namespace snakehead {

namespace {

// The executable's own path, "" where the system does not say
std::string executable_path()
{
#if defined(_WIN32)
    std::wstring w(260, L'\0');
    for (;;) {
        const DWORD n = GetModuleFileNameW(nullptr, w.data(), static_cast<DWORD>(w.size()));
        if (n == 0)
            return "";
        if (n < w.size()) {
            w.resize(n);
            break;
        }
        w.resize(w.size() * 2);   // (cut: a long path)
    }
    const int k = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
    std::string out(k > 0 ? static_cast<std::size_t>(k) : 0u, '\0');
    if (k > 0)
        WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()), out.data(), k, nullptr, nullptr);
    return out;
#elif defined(__EMSCRIPTEN__) || defined(SNAKEHEAD_MCU)
    return "";
#elif defined(__APPLE__)
    std::uint32_t n = 0;
    (void)_NSGetExecutablePath(nullptr, &n);
    std::string out(n + 1, '\0');
    if (_NSGetExecutablePath(out.data(), &n) != 0)
        return "";
    out.resize(out.find('\0'));
    if (char* const real = realpath(out.c_str(), nullptr); real != nullptr) {
        out = real;
        std::free(real);
    }
    return out;
#else
    std::string out(256, '\0');
    for (;;) {
        const ssize_t n = readlink("/proc/self/exe", out.data(), out.size());
        if (n < 0)
            return "";
        if (static_cast<std::size_t>(n) < out.size()) {
            out.resize(static_cast<std::size_t>(n));
            return out;
        }
        out.resize(out.size() * 2);
    }
#endif
}

#if !defined(_WIN32) && !defined(__EMSCRIPTEN__) && !defined(SNAKEHEAD_MCU)
bool is_directory(const std::string& path)
{
    struct stat st;
    return stat(path.c_str(), &st) == 0 && S_ISDIR(st.st_mode);
}
#endif

// The directory of the program's files, with a separator at its end: the executable's own; or
// share/NAME beside its bin/ (an AppImage, an installed program); or an .app's Contents/Resources
std::string find_place()
{
#if defined(__EMSCRIPTEN__)
    const int n = snakehead_wasm_place(nullptr, 0);
    if (n == 0)
        return "/";
    std::string out(static_cast<std::size_t>(n) + 1, '\0');
    (void)snakehead_wasm_place(out.data(), n + 1);
    out.resize(static_cast<std::size_t>(n));
    return out;
#else
    const std::string exe = executable_path();
#if defined(_WIN32)
    const std::size_t slash = exe.find_last_of("\\/");
#else
    const std::size_t slash = exe.find_last_of('/');
#endif
    if (slash == std::string::npos)
        return "";
    const std::string dir = exe.substr(0, slash + 1);
#if !defined(_WIN32) && !defined(SNAKEHEAD_MCU)
    if (dir.ends_with("/bin/"))
        if (const std::string share = dir.substr(0, dir.size() - 4) + "share/" + exe.substr(slash + 1) + "/"; is_directory(share))
            return share;
#if defined(__APPLE__)
    if (dir.ends_with("/Contents/MacOS/"))
        return dir.substr(0, dir.size() - 6) + "Resources/";
#endif
#endif
    return dir;
#endif
}

std::string given_place;   // set_program_place()'s

}  // namespace

void set_program_place(const char* dir) { given_place = dir; }

str program_file(const str& name)
{
    static const std::string found = find_place();
    std::string path = (given_place.empty() ? found : given_place) + std::string(name.view());
#if defined(_WIN32)
    for (char& c : path)
        if (c == '/')
            c = '\\';
#endif
    return str(path);
}

}  // namespace snakehead
