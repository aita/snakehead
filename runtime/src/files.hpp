// SPDX-License-Identifier: MIT
// What the runtime itself reads and writes of files (its own, not installed): a source map, a symboliser's
// answer, a trace. By descriptor, without the C library's streams (docs/design/output.md).
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <cerrno>
#include <cstddef>
#include <string>
#include <string_view>
#if defined(_WIN32)
#include <fcntl.h>
#include <io.h>
#include <share.h>
#include <sys/stat.h>
#else
#include <fcntl.h>
#include <unistd.h>
#endif
#if defined(__linux__) && !defined(__EMSCRIPTEN__)
#include <spawn.h>
#include <sys/wait.h>
#endif
#endif

namespace snakehead::detail {

// The file's descriptor, or -1.
inline int open_file(const char* name, bool writes)
{
#if defined(_WIN32)
    int fd = -1;
    const int how = (writes ? _O_WRONLY | _O_CREAT | _O_TRUNC : _O_RDONLY) | _O_BINARY | _O_NOINHERIT;
    return _sopen_s(&fd, name, how, _SH_DENYNO, _S_IREAD | _S_IWRITE) == 0 ? fd : -1;
#else
    return ::open(name, (writes ? O_WRONLY | O_CREAT | O_TRUNC : O_RDONLY) | O_CLOEXEC, 0666);
#endif
}

inline void close_file(int fd)
{
#if defined(_WIN32)
    _close(fd);
#else
    ::close(fd);
#endif
}

#if defined(_WIN32)
// The same, to read, of a name in the system's own characters.
inline int open_file(const wchar_t* name)
{
    int fd = -1;
    return _wsopen_s(&fd, name, _O_RDONLY | _O_BINARY | _O_NOINHERIT, _SH_DENYNO, _S_IREAD) == 0 ? fd : -1;
}
#endif

// The next n bytes of it: how many there were before its end or an error.
inline std::size_t read_bytes(int fd, void* to, std::size_t n)
{
    std::size_t have = 0;
    while (have < n) {
#if defined(_WIN32)
        const std::size_t left = n - have;
        const int got = _read(fd, static_cast<char*>(to) + have, static_cast<unsigned>(left < 0x40000000 ? left : 0x40000000));
#else
        const ssize_t got = ::read(fd, static_cast<char*>(to) + have, n - have);
        if (got < 0 && errno == EINTR)
            continue;
#endif
        if (got <= 0)
            break;
        have += static_cast<std::size_t>(got);
    }
    return have;
}

// What is left to read of it; after an error, what came before.
inline std::string read_rest(int fd)
{
    std::string out;
    char part[4096];
    for (;;) {
#if defined(_WIN32)
        const int got = _read(fd, part, sizeof part);
#else
        const ssize_t got = ::read(fd, part, sizeof part);
        if (got < 0 && errno == EINTR)
            continue;
#endif
        if (got <= 0)
            return out;
        out.append(part, static_cast<std::size_t>(got));
    }
}

// Whether all of it went. (An error loses the rest)
inline bool write_whole(int fd, std::string_view text)
{
    while (!text.empty()) {
#if defined(_WIN32)
        const int put = _write(fd, text.data(), static_cast<unsigned>(text.size() < 0x40000000 ? text.size() : 0x40000000));
#else
        const ssize_t put = ::write(fd, text.data(), text.size());
        if (put < 0 && errno == EINTR)
            continue;
#endif
        if (put <= 0)
            return false;
        text.remove_prefix(static_cast<std::size_t>(put));
    }
    return true;
}

#if defined(__linux__) && !defined(__EMSCRIPTEN__)
// What a shell's command writes to its standard output; empty if it cannot be run.
inline std::string output_of(const char* command)
{
    int ends[2];
    if (::pipe2(ends, O_CLOEXEC) != 0)
        return {};
    posix_spawn_file_actions_t actions;
    if (posix_spawn_file_actions_init(&actions) != 0) {
        ::close(ends[0]);
        ::close(ends[1]);
        return {};
    }
    // (dup2 onto the same number, where standard output was closed, keeps it open for the child: glibc 2.29, musl)
    posix_spawn_file_actions_adddup2(&actions, ends[1], 1);
    const char* const words[] = {"sh", "-c", command, nullptr};
    pid_t child = 0;
    const int error = posix_spawn(&child, "/bin/sh", &actions, nullptr, const_cast<char* const*>(words), environ);
    posix_spawn_file_actions_destroy(&actions);
    ::close(ends[1]);
    std::string out;
    if (error == 0) {
        out = read_rest(ends[0]);
        while (::waitpid(child, nullptr, 0) < 0 && errno == EINTR) {
        }
    }
    ::close(ends[0]);
    return out;
}
#endif

// The next line of a text, without its end, taken off it; false at its end.
inline bool next_line(std::string_view& text, std::string& line)
{
    if (text.empty())
        return false;
    const std::size_t end = text.find('\n');
    line = text.substr(0, end);
    text.remove_prefix(end == std::string_view::npos ? text.size() : end + 1);
    while (!line.empty() && line.back() == '\r')
        line.pop_back();
    return true;
}

}  // namespace snakehead::detail
