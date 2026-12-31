// SPDX-License-Identifier: MIT
// What runtime/native/socket.cpp and ssl.cpp include of the system's and of C++'s: the same in the header form and in a module's global
// fragment.
#pragma once

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <climits>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <string_view>

#if defined(_WIN32)
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#define _WINSOCK_DEPRECATED_NO_WARNINGS
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <netioapi.h>
namespace snakehead::socket {
using Count = int;   // of recv() and send()
}
#else
#include <arpa/inet.h>
#include <fcntl.h>
#include <net/if.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <sys/un.h>
#include <unistd.h>
namespace snakehead::socket {
using Count = std::size_t;
}
#endif

namespace snakehead::socket {

#if defined(_WIN32)
using Handle = SOCKET;
using Length = int;
constexpr Handle no_handle = INVALID_SOCKET;
inline std::int64_t failed(int e) { return -65536 - static_cast<std::int64_t>(e); }
inline int last_error() { return WSAGetLastError(); }
inline bool would_block(int e) { return e == WSAEWOULDBLOCK; }
inline bool in_progress(int e) { return e == WSAEWOULDBLOCK || e == WSAEINPROGRESS; }
constexpr int interrupted = WSAEINTR;
inline void close_handle(Handle h) { (void)closesocket(h); }
inline void start()
{
    static const int started = [] {
        WSADATA data;
        return WSAStartup(MAKEWORD(2, 2), &data);
    }();
    (void)started;
}
#else
using Handle = int;
using Length = socklen_t;
constexpr Handle no_handle = -1;
inline std::int64_t failed(int e) { return -static_cast<std::int64_t>(e); }
inline int last_error() { return errno; }
inline bool would_block(int e) { return e == EAGAIN || e == EWOULDBLOCK; }
inline bool in_progress(int e) { return e == EINPROGRESS; }
constexpr int interrupted = EINTR;
inline void close_handle(Handle h) { (void)::close(h); }
inline void start() {}
#endif

// The time an operation has: none (it waits as long as it takes) where `seconds` is below zero.
class Until {
public:
    explicit Until(double seconds) : limited_(seconds >= 0), seconds_(seconds)
    {
        if (seconds > 0)
            end_ = Clock::now() + std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(std::min(seconds, 1e9)));
    }
    bool limited() const { return limited_; }
    bool waits() const { return seconds_ != 0; }
    // Milliseconds, rounded up; -1: no limit
    int left() const
    {
        if (!limited_)
            return -1;
        if (!waits())
            return 0;
        const auto d = std::chrono::duration_cast<std::chrono::microseconds>(end_ - Clock::now()).count();
        return d <= 0 ? 0 : static_cast<int>(std::min<std::int64_t>((d + 999) / 1000, INT_MAX));
    }

private:
    using Clock = std::chrono::steady_clock;
    bool limited_;
    double seconds_;
    Clock::time_point end_{};
};

// 1 once the socket is ready, 0 when the time is over, or an error.
inline std::int64_t wait_ready(Handle fd, bool writing, bool connecting, const Until& until)
{
#if defined(_WIN32)
    fd_set set, failing;
    FD_ZERO(&set);
    FD_SET(fd, &set);
    FD_ZERO(&failing);
    FD_SET(fd, &failing);
    const int ms = until.left();
    timeval tv{ms / 1000, (ms % 1000) * 1000};
    const int n = ::select(0, writing ? nullptr : &set, writing ? &set : nullptr, connecting ? &failing : nullptr, ms < 0 ? nullptr : &tv);
    return n < 0 ? failed(last_error()) : n > 0 ? 1 : 0;
#else
    if (fd < 0)   // (closed: poll() would pass over it)
        return failed(EBADF);
    pollfd p{fd, static_cast<short>(writing ? POLLOUT : POLLIN), 0};
    (void)connecting;
    const int n = ::poll(&p, 1, until.left());
    return n < 0 ? failed(errno) : n > 0 ? 1 : 0;
#endif
}

}  // namespace snakehead::socket
