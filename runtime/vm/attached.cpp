// SPDX-License-Identifier: MIT
// shvm's slot and the image it leads to (attached.hpp).
#include "attached.hpp"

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
#include "../src/files.hpp"

#ifndef SNAKEHEAD_VM_LIBRARIES   // (build.py, with --native)
#define SNAKEHEAD_VM_LIBRARIES ""
#endif

namespace snakehead::vm {

namespace {

// (volatile: its values are those of the file, not the ones the compiler sees here)
alignas(16) constinit volatile Slot slot{
    {'S', 'H', 'V', 'M', '-', 'S', 'L', 'O', 'T', '-', '\x91', '\xc3', '\x5e', '\xa8', '\x17', '\xf2'},
    1, image_version, 0, 0, 0, SNAKEHEAD_VM_LIBRARIES};

// This executable's file, open to read; -1 where the system does not say which it is
int open_self()
{
#if defined(_WIN32)
    std::vector<wchar_t> name(260);
    for (;;) {
        const DWORD n = GetModuleFileNameW(nullptr, name.data(), static_cast<DWORD>(name.size()));
        if (n == 0)
            return -1;
        if (n < name.size())
            return detail::open_file(name.data());
        name.resize(name.size() * 2);   // (cut: a long path)
    }
#elif defined(__APPLE__)
    std::uint32_t n = 0;
    (void)_NSGetExecutablePath(nullptr, &n);
    std::vector<char> name(n + 1);
    return _NSGetExecutablePath(name.data(), &n) == 0 ? detail::open_file(name.data(), false) : -1;
#else
    return detail::open_file("/proc/self/exe", false);
#endif
}

// The place moved to, or -1: the end, or a place counted from the start
std::int64_t go_to(int fd, std::int64_t at, bool end)
{
#if defined(_WIN32)
    return _lseeki64(fd, at, end ? 2 : 0);   // (SEEK_END, SEEK_SET: stdio.h's there)
#else
    return static_cast<std::int64_t>(::lseek(fd, static_cast<off_t>(at), end ? SEEK_END : SEEK_SET));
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
    const int f = open_self();
    if (f < 0) {
        a.error = "the program cannot read its own file";
        return a;
    }
    // (the size against the file's own before memory is made for it)
    const std::int64_t end = go_to(f, 0, true);
    if (end < 0 || offset > static_cast<std::uint64_t>(end) || size > static_cast<std::uint64_t>(end) - offset) {
        detail::close_file(f);
        a.error = "the program is damaged (its file is cut)";
        return a;
    }
    a.size = static_cast<std::size_t>(size);
    a.words.resize((a.size + 3) / 4);
    const std::size_t got = go_to(f, static_cast<std::int64_t>(offset), false) < 0 ? 0 : detail::read_bytes(f, a.words.data(), a.size);
    detail::close_file(f);
    std::uint64_t h = 14695981039346656037u;
    const auto* bytes = reinterpret_cast<const std::uint8_t*>(a.words.data());
    for (std::size_t i = 0; i < got; i++)
        h = (h ^ bytes[i]) * 1099511628211u;
    if (got != a.size || h != digest)
        a.error = "the program is damaged (its bytecode is not what was built)";
    return a;
}

}  // namespace snakehead::vm
