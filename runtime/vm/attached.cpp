// SPDX-License-Identifier: MIT
// shvm's slot and the image it leads to (attached.hpp).
#include "attached.hpp"

#include <cstdio>
#include <cstdlib>

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#elif defined(__APPLE__)
#include <mach-o/dyld.h>
#endif

#include "vm.hpp"

#ifndef SNAKEHEAD_VM_LIBRARIES   // (build.py, with --native)
#define SNAKEHEAD_VM_LIBRARIES ""
#endif

namespace snakehead::vm {

namespace {

// (volatile: its values are those of the file, not the ones the compiler sees here)
alignas(16) constinit volatile Slot slot{
    {'S', 'H', 'V', 'M', '-', 'S', 'L', 'O', 'T', '-', '\x91', '\xc3', '\x5e', '\xa8', '\x17', '\xf2'},
    1, image_version, 0, 0, 0, SNAKEHEAD_VM_LIBRARIES};

// This executable's file, open to read; null where the system does not say which it is
std::FILE* open_self()
{
#if defined(_WIN32)
    std::vector<wchar_t> name(260);
    for (;;) {
        const DWORD n = GetModuleFileNameW(nullptr, name.data(), static_cast<DWORD>(name.size()));
        if (n == 0)
            return nullptr;
        if (n < name.size())
            return _wfopen(name.data(), L"rb");
        name.resize(name.size() * 2);   // (cut: a long path)
    }
#elif defined(__APPLE__)
    std::uint32_t n = 0;
    (void)_NSGetExecutablePath(nullptr, &n);
    std::vector<char> name(n + 1);
    return _NSGetExecutablePath(name.data(), &n) == 0 ? std::fopen(name.data(), "rb") : nullptr;
#else
    return std::fopen("/proc/self/exe", "rb");
#endif
}

}  // namespace

Attached attached_image()
{
    Attached a;
    const std::uint64_t offset = slot.offset, size = slot.size, digest = slot.digest;
    if (offset == 0)
        return a;
    a.any = true;
    std::FILE* f = open_self();
    if (f == nullptr) {
        a.error = "the program cannot read its own file";
        return a;
    }
    // (the size against the file's own before memory is made for it)
    std::fseek(f, 0, SEEK_END);
    const long end = std::ftell(f);
    if (end < 0 || offset > static_cast<std::uint64_t>(end) || size > static_cast<std::uint64_t>(end) - offset) {
        std::fclose(f);
        a.error = "the program is damaged (its file is cut)";
        return a;
    }
    a.size = static_cast<std::size_t>(size);
    a.words.resize((a.size + 3) / 4);
    std::fseek(f, static_cast<long>(offset), SEEK_SET);
    const std::size_t got = std::fread(a.words.data(), 1, a.size, f);
    std::fclose(f);
    std::uint64_t h = 14695981039346656037u;
    const auto* bytes = reinterpret_cast<const std::uint8_t*>(a.words.data());
    for (std::size_t i = 0; i < got; i++)
        h = (h ^ bytes[i]) * 1099511628211u;
    if (got != a.size || h != digest)
        a.error = "the program is damaged (its bytecode is not what was built)";
    return a;
}

}  // namespace snakehead::vm
