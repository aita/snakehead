// SPDX-License-Identifier: MIT AND PSF-2.0
// Snakehead runtime: the system's sockets (stdlib/socket.py; docs/design/socket.md). Built only for a program
// that imports socket.
//
// Which calls each step makes and how a timeout is kept are those of CPython 3.14's Modules/socketmodule.c
// (sock_call_impl, internal_connect, setipaddr, makesockaddr).
// Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
// Agreement, with the rest of CPython's LICENSE (runtime/LICENSE-CPYTHON in this repository). Changes: C++;
// one function for each operation, an error its number, which the Python module raises.
//
// A result below zero is an error: -errno, -(65536 + WSAGetLastError()) on Windows, or timed_out. An address
// is the system's sockaddr, in a bytes. A call that a signal interrupted comes back with -EINTR, as Python
// takes a Ctrl+C first and makes it again with the time that is left.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include "socket_system.hpp"

#include "snakehead/snakehead.hpp"
#endif

namespace snakehead::socket {

namespace {

using native::Failure;
using native::Reply;
using native::Resource;

// (what no errno and no Win32 error is: stdlib/socket.py's _TIMED_OUT)
constexpr std::int64_t timed_out = -1000000000;
#if defined(MSG_NOSIGNAL)
constexpr int quiet = MSG_NOSIGNAL;   // (a host's process may not ignore SIGPIPE)
#else
constexpr int quiet = 0;
#endif

Handle handle(Int fd) { return static_cast<Handle>(fd.value()); }
int c_int(Int n) { return static_cast<int>(n.value()); }

// An open socket of the program's, closed by the collector where the program let go of it.
struct Open {
    std::atomic<bool> open{true};
    Handle fd;
    explicit Open(Handle h) : fd(h) {}
};
void release(void* p) noexcept
{
    auto* const s = static_cast<Open*>(p);
    if (s->open.exchange(false))
        close_handle(s->fd);
    delete s;
}

struct Address {
    sockaddr_storage at{};
    Length size = 0;

    sockaddr* get() { return reinterpret_cast<sockaddr*>(&at); }
    Address() = default;
    explicit Address(const bytes& raw)
    {
        const std::string_view v = raw.view();
        size = static_cast<Length>(std::min(v.size(), sizeof at));
        std::memcpy(&at, v.data(), static_cast<std::size_t>(size));
    }
    std::string_view view() const { return {reinterpret_cast<const char*>(&at), static_cast<std::size_t>(size)}; }
    int family() const { return size > 0 ? at.ss_family : -1; }
};

#if defined(MSG_DONTWAIT) && !defined(_WIN32)
constexpr int at_once = MSG_DONTWAIT;
#else
constexpr int at_once = 0;
#endif

// sock_call(): f(flags) gives what the system's call does with these flags beside its own, once the socket is ready where there is a
// timeout. Without one the call is tried at once and the wait is poll()'s, as the system would go on with a call that waits
// after a signal (SA_RESTART), and a Ctrl+C would not end it. `first`: a call that takes no flags, or must not be split (MSG_WAITALL): the
// wait comes before it. The thread is in a wait.
template <class F>
std::int64_t call(Handle fd, bool writing, const Until& until, bool first, F&& f)
{
    const bool limited = until.limited() && until.waits();
    const bool forever = !until.limited() && at_once != 0;
    bool wait = limited || (forever && first);
    while (true) {
        if (wait) {
            const std::int64_t ready = wait_ready(fd, writing, false, until);
            if (ready < 0)
                return ready;
            if (ready == 0)
                return timed_out;
        }
        const std::int64_t r = f(forever && !first ? at_once : 0);
        if (r >= 0)
            return r;
        const int e = last_error();
        if ((limited || forever) && would_block(e)) {   // (or another thread was first, or the checksum was wrong)
            wait = true;
            continue;
        }
        return failed(e);
    }
}
// Whether a call with these flags is made as it is, and waits for nothing here
bool whole([[maybe_unused]] int flags)
{
#if defined(MSG_WAITALL) && defined(MSG_DONTWAIT)
    return (flags & (MSG_WAITALL | MSG_DONTWAIT)) == MSG_WAITALL;
#else
    return false;
#endif
}
Until until_of(double timeout, [[maybe_unused]] int flags)
{
#if defined(MSG_DONTWAIT)
    if ((flags & MSG_DONTWAIT) != 0 && timeout < 0)
        return Until(0);
#endif
    return Until(timeout);
}

// What a call gives back, in C++'s memory: no heap object is made under Blocked.
Any reply(std::int64_t left, std::string_view data = {}, std::string_view message = {}, Handle made = no_handle, bool failure = false)
{
    const str text(message);
    const bytes content(data);
    Resource* resource = nullptr;
    if (made != no_handle) {
        resource = make<Resource>();
        resource->p = new Open(made);
        resource->release = &release;
    }
    auto* const r = make<Reply>();
    r->failure = failure ? Failure::module_error : Failure::none;
    r->left = left;
    r->message = snakehead::stored_new(r, text);
    r->data = snakehead::stored_new(r, content);
    r->made = snakehead::stored_new(r, resource);
    return Any::of_object(&Reply::descriptor, r);
}

// Room for what is received, on the thread's stack where it is little.
class Room {
public:
    explicit Room(std::size_t n) : big_(n > sizeof small_ ? new char[n] : nullptr) {}
    char* get() { return big_ != nullptr ? big_.get() : small_; }

private:
    char small_[4096];
    std::unique_ptr<char[]> big_;
};

void close_on_exec([[maybe_unused]] Handle fd)
{
#if defined(_WIN32)
    (void)SetHandleInformation(reinterpret_cast<HANDLE>(fd), HANDLE_FLAG_INHERIT, 0);
#else
    (void)fcntl(fd, F_SETFD, FD_CLOEXEC);
#endif
}

std::int64_t blocking(Handle fd, bool on)
{
#if defined(_WIN32)
    u_long mode = on ? 0 : 1;
    return ioctlsocket(fd, FIONBIO, &mode) == 0 ? 0 : failed(last_error());
#else
    const int flags = fcntl(fd, F_GETFL, 0);
    if (flags < 0)
        return failed(errno);
    const int wanted = on ? flags & ~O_NONBLOCK : flags | O_NONBLOCK;
    return wanted == flags || fcntl(fd, F_SETFL, wanted) == 0 ? 0 : failed(errno);
#endif
}

#if defined(_WIN32)
std::string gai_text(int e)
{
    char text[512];
    const DWORD n = FormatMessageA(FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS | FORMAT_MESSAGE_MAX_WIDTH_MASK, nullptr,
                                   static_cast<DWORD>(e), 0, text, sizeof text, nullptr);
    std::string s(text, n);
    while (!s.empty() && (s.back() == ' ' || s.back() == '.'))
        s.pop_back();
    return s;
}
#else
std::string gai_text(int e) { return gai_strerror(e); }
#endif

// An error of the resolver's: gaierror's number and text, or, for EAI_SYSTEM, `system` and the errno.
struct Resolved {
    int error = 0;
    int system = 0;
};
Resolved resolved(int e)
{
    Resolved r{e, 0};
#if defined(EAI_SYSTEM)
    if (e == EAI_SYSTEM)
        r.system = errno;
#endif
    return r;
}
Any gai_failed(const Resolved& r)
{
    if (r.system != 0)
        return reply(-static_cast<std::int64_t>(r.system));
    return reply(r.error, {}, gai_text(r.error), no_handle, true);
}

template <class T>
void put(std::string& to, const T& v) { to.append(reinterpret_cast<const char*>(&v), sizeof v); }

#define SNK_C(name) {#name, static_cast<std::int64_t>(name)},
struct Constant {
    const char* name;
    std::int64_t value;
};
const Constant constants[] = {
#include "socket_constants.inc"
#if defined(_WIN32)   // (there these are no macros)
    {"SHUT_RD", SD_RECEIVE},
    {"SHUT_WR", SD_SEND},
    {"SHUT_RDWR", SD_BOTH},
    SNK_C(IPPROTO_HOPOPTS) SNK_C(IPPROTO_ICMP) SNK_C(IPPROTO_IGMP) SNK_C(IPPROTO_TCP) SNK_C(IPPROTO_UDP) SNK_C(IPPROTO_IPV6)
    SNK_C(IPPROTO_ROUTING) SNK_C(IPPROTO_FRAGMENT) SNK_C(IPPROTO_ESP) SNK_C(IPPROTO_AH) SNK_C(IPPROTO_ICMPV6) SNK_C(IPPROTO_NONE)
    SNK_C(IPPROTO_DSTOPTS) SNK_C(IPPROTO_RAW)
#endif
};
#undef SNK_C

}  // namespace

Int constant(const str& name)
{
    for (const Constant& c : constants)
        if (name.view() == c.name)
            return Int(c.value);
    return Int(-1);
}

// -- a socket ------------------------------------------------------------------------------

Any open(Int family, Int type, Int proto)
{
    start();
#if defined(SOCK_CLOEXEC)
    Handle fd = ::socket(c_int(family), c_int(type) | SOCK_CLOEXEC, c_int(proto));
#else
    Handle fd = ::socket(c_int(family), c_int(type), c_int(proto));
#endif
    if (fd == no_handle)
        return reply(failed(last_error()));
    close_on_exec(fd);
    return reply(static_cast<std::int64_t>(fd), {}, {}, fd);
}

Any adopt(Int fd)
{
    start();
    return reply(fd.value(), {}, {}, handle(fd));
}

Any pair([[maybe_unused]] Int family, [[maybe_unused]] Int type, [[maybe_unused]] Int proto)
{
#if defined(_WIN32)
    return reply(failed(WSAEOPNOTSUPP));
#else
    int fds[2];
    if (::socketpair(c_int(family), c_int(type), c_int(proto), fds) != 0)
        return reply(failed(errno));
    close_on_exec(fds[0]);
    close_on_exec(fds[1]);
    std::string both;
    put(both, static_cast<std::int64_t>(fds[0]));
    put(both, static_cast<std::int64_t>(fds[1]));
    return reply(0, both);
#endif
}

// `s`: the resource; with `keep` the descriptor stays open (detach()).
Int close(const Any& s, bool keep)
{
    Resource* const r = native::resource_of(s, &release);
    if (r == nullptr)
        return Int{};
    auto* const o = static_cast<Open*>(r->p);
    if (!o->open.exchange(false) || keep)
        return Int(0);
    const Handle fd = o->fd;
    const shadow::Kept<Resource*> kept(r);
    const threading::Blocked waiting;   // (SO_LINGER)
#if defined(_WIN32)
    const bool good = closesocket(fd) == 0 || last_error() == WSAECONNRESET;
#else
    const bool good = ::close(fd) == 0 || errno == ECONNRESET || errno == EINTR;
#endif
    return Int(good ? 0 : failed(last_error()));
}

Int close_fd(Int fd)
{
    const threading::Blocked waiting;
#if defined(_WIN32)
    return Int(closesocket(handle(fd)) == 0 || last_error() == WSAECONNRESET ? 0 : failed(last_error()));
#else
    return Int(::close(handle(fd)) == 0 || errno == ECONNRESET ? 0 : failed(errno));
#endif
}

Int duplicate(Int fd)
{
#if defined(_WIN32)
    WSAPROTOCOL_INFOW info;
    if (WSADuplicateSocketW(handle(fd), GetCurrentProcessId(), &info) != 0)
        return Int(failed(last_error()));
    const Handle made = WSASocketW(FROM_PROTOCOL_INFO, FROM_PROTOCOL_INFO, FROM_PROTOCOL_INFO, &info, 0, WSA_FLAG_OVERLAPPED | WSA_FLAG_NO_HANDLE_INHERIT);
    return Int(made == no_handle ? failed(last_error()) : static_cast<std::int64_t>(made));
#else
    const int made = fcntl(handle(fd), F_DUPFD_CLOEXEC, 0);
    return Int(made < 0 ? failed(errno) : static_cast<std::int64_t>(made));
#endif
}

Int set_blocking(Int fd, bool on) { return Int(blocking(handle(fd), on)); }

bool is_blocking([[maybe_unused]] Int fd)
{
#if defined(_WIN32)
    return true;
#else
    return (fcntl(handle(fd), F_GETFL, 0) & O_NONBLOCK) == 0;
#endif
}

// -1 on: what it is
Int inheritable(Int fd, Int on)
{
#if defined(_WIN32)
    const auto h = reinterpret_cast<HANDLE>(handle(fd));
    DWORD flags = 0;
    if (on.value() >= 0)
        return Int(SetHandleInformation(h, HANDLE_FLAG_INHERIT, on.value() != 0 ? HANDLE_FLAG_INHERIT : 0) ? 0 : failed(static_cast<int>(GetLastError())));
    return Int(GetHandleInformation(h, &flags) ? static_cast<std::int64_t>((flags & HANDLE_FLAG_INHERIT) != 0) : failed(static_cast<int>(GetLastError())));
#else
    const int flags = fcntl(handle(fd), F_GETFD, 0);
    if (flags < 0)
        return Int(failed(errno));
    if (on.value() < 0)
        return Int(static_cast<std::int64_t>((flags & FD_CLOEXEC) == 0));
    return Int(fcntl(handle(fd), F_SETFD, on.value() != 0 ? flags & ~FD_CLOEXEC : flags | FD_CLOEXEC) == 0 ? 0 : failed(errno));
#endif
}

Int wait(Int fd, bool writing, double timeout)
{
    const threading::Blocked waiting;
    return Int(wait_ready(handle(fd), writing, false, Until(timeout)));
}

// internal_connect(). `again`: it was interrupted, and goes on in the system. Without a timeout the socket does not block meanwhile, as
// for call().
Int connect(Int fd, const bytes& address, double timeout, bool again)
{
    Address a(address);
    const Until until(timeout);
    const Handle h = handle(fd);
    const bool forever = !until.limited() && at_once != 0;
    const threading::Blocked waiting;
    const auto done = [&](std::int64_t r) {
        if (forever)
            (void)blocking(h, true);
        return Int(r);
    };
    if (!again) {
        if (forever)
            (void)blocking(h, false);
        if (::connect(h, a.get(), a.size) == 0)
            return done(0);
        int e = last_error();
        if (forever && would_block(e)) {   // (a Unix socket's queue is full: it waits in the call)
            (void)blocking(h, true);
            if (::connect(h, a.get(), a.size) == 0)
                return Int(0);
            e = last_error();
        }
        if (!(in_progress(e) || e == interrupted) || (until.limited() && !until.waits()))
            return done(failed(e));
#if defined(_WIN32)
        if (!until.limited())
            return Int(failed(e));
#endif
    }
    const std::int64_t ready = wait_ready(h, true, true, until);
    if (ready < 0)
        return ready == failed(interrupted) ? Int(-4) : done(ready);
    if (ready == 0)
        return Int(timed_out);
    int e = 0;
    Length n = sizeof e;
    if (getsockopt(h, SOL_SOCKET, SO_ERROR, reinterpret_cast<char*>(&e), &n) != 0)
        return done(failed(last_error()));
#if !defined(_WIN32)
    if (e == EISCONN)
        e = 0;
#endif
    return done(e == 0 ? 0 : failed(e));
}

Int bind(Int fd, const bytes& address)
{
    Address a(address);
    return Int(::bind(handle(fd), a.get(), a.size) == 0 ? 0 : failed(last_error()));
}

Int listen(Int fd, Int backlog)
{
    return Int(::listen(handle(fd), static_cast<int>(std::clamp<std::int64_t>(backlog.value(), 0, INT_MAX))) == 0 ? 0 : failed(last_error()));
}

// left: the new descriptor; data: who it is
Any accept(Int fd, double timeout)
{
    Address from;
    std::int64_t r;
    {
        const threading::Blocked waiting;
        const Handle h = handle(fd);
        r = call(h, false, Until(timeout), true, [&](int) -> std::int64_t {
            from.size = sizeof from.at;
#if defined(__linux__)
            return ::accept4(h, from.get(), &from.size, SOCK_CLOEXEC);
#else
            const Handle made = ::accept(h, from.get(), &from.size);
            if (made == no_handle)
                return -1;
            close_on_exec(made);
            return static_cast<std::int64_t>(made);
#endif
        });
    }
    return reply(r, r < 0 ? std::string_view() : from.view());
}

Any recv(Int fd, Int size, Int flags, double timeout)
{
    const auto n = static_cast<std::size_t>(size.value());
    Room room(n);
    std::int64_t r;
    {
        const threading::Blocked waiting;
        const Handle h = handle(fd);
        r = call(h, false, until_of(timeout, c_int(flags)), whole(c_int(flags)), [&](int more) -> std::int64_t { return ::recv(h, room.get(), static_cast<Count>(std::min<std::size_t>(n, INT_MAX)), c_int(flags) | more); });
    }
    return reply(r, std::string_view(room.get(), r > 0 ? std::min(static_cast<std::size_t>(r), n) : 0));   // (MSG_TRUNC gives the whole length)
}

// data: the address' length in four bytes, the address, and what was received
Any recvfrom(Int fd, Int size, Int flags, double timeout)
{
    const auto n = static_cast<std::size_t>(size.value());
    Address from;
    std::string data(4 + sizeof from.at + n, '\0');
    char* const at = data.data() + 4 + sizeof from.at;
    std::int64_t r;
    {
        const threading::Blocked waiting;
        const Handle h = handle(fd);
        r = call(h, false, until_of(timeout, c_int(flags)), whole(c_int(flags)), [&](int more) -> std::int64_t {
            from.size = sizeof from.at;
            return ::recvfrom(h, at, static_cast<Count>(std::min<std::size_t>(n, INT_MAX)), c_int(flags) | more, from.get(), &from.size);
        });
    }
    if (r < 0)
        return reply(r);
    const std::string_view who = from.view();
    const std::size_t start = sizeof from.at - who.size();
    const auto length = static_cast<std::uint32_t>(who.size());
    std::memcpy(data.data() + start, &length, 4);
    std::memcpy(data.data() + start + 4, who.data(), who.size());
    return reply(r, std::string_view(data).substr(start, 4 + who.size() + std::min(static_cast<std::size_t>(r), n)));
}

// data[at:], as much of it as the system takes; to `address` where it is not empty
Int send(Int fd, const bytes& data, Int at, Int flags, const bytes& address, double timeout)
{
    const std::string_view rest = data.view().substr(static_cast<std::size_t>(at.value()));
    Address to(address);
    const shadow::Kept<bytes> kept(data);
    const threading::Blocked waiting;
    const Handle h = handle(fd);
    return Int(call(h, true, until_of(timeout, c_int(flags)), false, [&](int more) -> std::int64_t {
        const auto n = static_cast<Count>(std::min<std::size_t>(rest.size(), INT_MAX));
        return to.size == 0 ? ::send(h, rest.data(), n, c_int(flags) | quiet | more) : ::sendto(h, rest.data(), n, c_int(flags) | quiet | more, to.get(), to.size);
    }));
}

// sendmsg() with ancillary data: for each piece of it its level, type and length in 32 bits, and the data
Int send_message([[maybe_unused]] Int fd, [[maybe_unused]] const bytes& data, [[maybe_unused]] const bytes& ancillary, [[maybe_unused]] Int flags,
                 [[maybe_unused]] const bytes& address, [[maybe_unused]] double timeout)
{
#if defined(_WIN32)
    return Int(failed(WSAEOPNOTSUPP));
#else
    const std::string content(data.view());
    std::string_view pieces = ancillary.view();
    Address to(address);
    std::string control;
    while (pieces.size() >= 12) {
        std::int32_t head[3];
        std::memcpy(head, pieces.data(), 12);
        const auto n = static_cast<std::size_t>(head[2]);
        cmsghdr h{};
        h.cmsg_len = CMSG_LEN(n);
        h.cmsg_level = head[0];
        h.cmsg_type = head[1];
        const std::size_t at = control.size();
        control.resize(at + CMSG_SPACE(n));
        std::memcpy(control.data() + at, &h, sizeof h);
        std::memcpy(control.data() + at + CMSG_LEN(0), pieces.data() + 12, n);
        pieces.remove_prefix(12 + n);
    }
    iovec v{const_cast<char*>(content.data()), content.size()};
    msghdr m{};
    m.msg_name = to.size == 0 ? nullptr : to.get();
    m.msg_namelen = to.size;
    m.msg_iov = &v;
    m.msg_iovlen = 1;
    m.msg_control = control.empty() ? nullptr : control.data();
    m.msg_controllen = static_cast<decltype(m.msg_controllen)>(control.size());
    const threading::Blocked waiting;
    const Handle h = handle(fd);
    return Int(call(h, true, until_of(timeout, c_int(flags)), false, [&](int more) -> std::int64_t { return ::sendmsg(h, &m, c_int(flags) | quiet | more); }));
#endif
}

// left: how much was received; data: the message's flags, the address' length and the ancillary data's in 32 bits each, the address, the
// ancillary data (as send_message()'s) and what was received
Any receive_message([[maybe_unused]] Int fd, [[maybe_unused]] Int size, [[maybe_unused]] Int ancillary, [[maybe_unused]] Int flags, [[maybe_unused]] double timeout)
{
#if defined(_WIN32)
    return reply(failed(WSAEOPNOTSUPP));
#else
    std::string content(static_cast<std::size_t>(size.value()), '\0');
    std::string control(static_cast<std::size_t>(ancillary.value()), '\0');
    Address from;
    iovec v{content.data(), content.size()};
    msghdr m{};
    std::int64_t r;
    {
        const threading::Blocked waiting;
        const Handle h = handle(fd);
        r = call(h, false, until_of(timeout, c_int(flags)), whole(c_int(flags)), [&](int more) -> std::int64_t {
            m.msg_name = from.get();
            m.msg_namelen = sizeof from.at;
            m.msg_iov = &v;
            m.msg_iovlen = 1;
            m.msg_control = control.empty() ? nullptr : control.data();
            m.msg_controllen = static_cast<decltype(m.msg_controllen)>(control.size());
            return ::recvmsg(h, &m, c_int(flags) | more);
        });
    }
    if (r < 0)
        return reply(r);
    from.size = m.msg_namelen;
    std::string pieces;
    for (cmsghdr* c = m.msg_controllen > 0 ? CMSG_FIRSTHDR(&m) : nullptr; c != nullptr; c = CMSG_NXTHDR(&m, c)) {
        const char* const start = reinterpret_cast<const char*>(CMSG_DATA(c));
        const char* const end = static_cast<const char*>(m.msg_control) + m.msg_controllen;   // (cut off: MSG_CTRUNC)
        const auto n = std::min<std::ptrdiff_t>(static_cast<std::ptrdiff_t>(c->cmsg_len) - static_cast<std::ptrdiff_t>(CMSG_LEN(0)), end - start);
        put(pieces, static_cast<std::int32_t>(c->cmsg_level));
        put(pieces, static_cast<std::int32_t>(c->cmsg_type));
        put(pieces, static_cast<std::int32_t>(std::max<std::ptrdiff_t>(n, 0)));
        pieces.append(start, static_cast<std::size_t>(std::max<std::ptrdiff_t>(n, 0)));
    }
    std::string all;
    put(all, static_cast<std::int32_t>(m.msg_flags));
    put(all, static_cast<std::int32_t>(from.size));
    put(all, static_cast<std::int32_t>(pieces.size()));
    all.append(from.view()).append(pieces).append(content, 0, std::min(static_cast<std::size_t>(r), content.size()));
    return reply(r, all);
#endif
}
Int message_space([[maybe_unused]] Int size, [[maybe_unused]] bool padded)
{
#if defined(_WIN32)
    return Int(0);
#else
    const auto n = static_cast<std::size_t>(size.value());
    return Int(static_cast<std::int64_t>(padded ? CMSG_SPACE(n) : CMSG_LEN(n)));
#endif
}

Int shutdown(Int fd, Int how) { return Int(::shutdown(handle(fd), c_int(how)) == 0 ? 0 : failed(last_error())); }

Any name(Int fd, bool peer)
{
    Address a;
    a.size = sizeof a.at;
    const int r = peer ? ::getpeername(handle(fd), a.get(), &a.size) : ::getsockname(handle(fd), a.get(), &a.size);
    return r == 0 ? reply(0, a.view()) : reply(failed(last_error()));
}

// An option of `size` bytes; one of 0 is an int, in the reply's left
Any get_option(Int fd, Int level, Int option, Int size)
{
    if (size.value() == 0) {
        int v = 0;
        Length n = sizeof v;
        if (getsockopt(handle(fd), c_int(level), c_int(option), reinterpret_cast<char*>(&v), &n) != 0)
            return reply(failed(last_error()), {}, {}, no_handle, true);
        return reply(v);
    }
    char v[1024];
    auto n = static_cast<Length>(size.value());
    if (getsockopt(handle(fd), c_int(level), c_int(option), v, &n) != 0)
        return reply(failed(last_error()), {}, {}, no_handle, true);
    return reply(0, std::string_view(v, static_cast<std::size_t>(n)));
}
Int set_option(Int fd, Int level, Int option, Int value)
{
    const int v = c_int(value);
    return Int(setsockopt(handle(fd), c_int(level), c_int(option), reinterpret_cast<const char*>(&v), sizeof v) == 0 ? 0 : failed(last_error()));
}
Int set_option_bytes(Int fd, Int level, Int option, const bytes& value)
{
    const std::string_view v = value.view();
    return Int(setsockopt(handle(fd), c_int(level), c_int(option), v.data(), static_cast<Length>(v.size())) == 0 ? 0 : failed(last_error()));
}
Int set_option_none(Int fd, Int level, Int option, Int size)
{
    return Int(setsockopt(handle(fd), c_int(level), c_int(option), nullptr, static_cast<Length>(size.value())) == 0 ? 0 : failed(last_error()));
}

// -- addresses -----------------------------------------------------------------------------

Int family_of(const bytes& address) { return Int(static_cast<std::int64_t>(Address(address).family())); }

str host_of(const bytes& address)
{
    Address a(address);
    char text[INET6_ADDRSTRLEN] = "";
    if (a.family() == AF_INET)
        (void)inet_ntop(AF_INET, &reinterpret_cast<sockaddr_in*>(&a.at)->sin_addr, text, sizeof text);
    else if (a.family() == AF_INET6)
        (void)inet_ntop(AF_INET6, &reinterpret_cast<sockaddr_in6*>(&a.at)->sin6_addr, text, sizeof text);
    return str(std::string_view(text));
}

// 0: the port, 1: the flow, 2: the scope
Int number_of(const bytes& address, Int which)
{
    Address a(address);
    if (a.family() == AF_INET)
        return Int(static_cast<std::int64_t>(which.value() == 0 ? ntohs(reinterpret_cast<sockaddr_in*>(&a.at)->sin_port) : 0));
    const auto* const six = reinterpret_cast<sockaddr_in6*>(&a.at);
    return Int(static_cast<std::int64_t>(which.value() == 0 ? ntohs(six->sin6_port) : which.value() == 1 ? ntohl(six->sin6_flowinfo) : six->sin6_scope_id));
}

bytes internet(const bytes& address, Int port, Int flow, Int scope)
{
    Address a(address);
    const auto p = htons(static_cast<std::uint16_t>(port.value()));
    if (a.family() == AF_INET)
        reinterpret_cast<sockaddr_in*>(&a.at)->sin_port = p;
    else {
        auto* const six = reinterpret_cast<sockaddr_in6*>(&a.at);
        six->sin6_port = p;
        six->sin6_flowinfo = htonl(static_cast<std::uint32_t>(flow.value()));
        six->sin6_scope_id = static_cast<std::uint32_t>(scope.value());
    }
    return bytes(a.view());
}

// A Unix socket's address; empty where the path is too long, or the system has none
bytes local([[maybe_unused]] const bytes& path)
{
#if defined(_WIN32)
    return bytes{};
#else
    const std::string_view p = path.view();
    Address a;
    auto* const u = reinterpret_cast<sockaddr_un*>(&a.at);
#if defined(__linux__)
    const bool abstract = p.empty() || p.front() == '\0';   // (one of Linux's own names, or any free one)
#else
    const bool abstract = false;
#endif
    if (p.size() > sizeof u->sun_path || (!abstract && p.size() == sizeof u->sun_path))
        return bytes{};
    u->sun_family = AF_UNIX;
    std::memcpy(u->sun_path, p.data(), p.size());
    a.size = static_cast<Length>(offsetof(sockaddr_un, sun_path) + p.size() + (abstract ? 0 : 1));
    return bytes(a.view());
#endif
}

// Its path: up to the first zero, but for a name of Linux's own
bytes path_of([[maybe_unused]] const bytes& address)
{
#if defined(_WIN32)
    return bytes{};
#else
    const std::string_view v = address.view();
    if (v.size() <= offsetof(sockaddr_un, sun_path))
        return bytes{};
    const std::string_view p = v.substr(offsetof(sockaddr_un, sun_path));
    if (p.front() == '\0') {
#if defined(__linux__)
        return bytes(p);
#else
        return bytes{};
#endif
    }
    return bytes(p.substr(0, p.find('\0')));
#endif
}

// setipaddr(): the first address of a name, its port 0
Any resolve(const bytes& host, Int family)
{
    start();
    const std::string name(host.view());
    const int wanted = c_int(family);
    Address a;
    if (wanted == AF_INET || wanted == AF_INET6) {
        void* const where = wanted == AF_INET ? static_cast<void*>(&reinterpret_cast<sockaddr_in*>(&a.at)->sin_addr)
                                              : static_cast<void*>(&reinterpret_cast<sockaddr_in6*>(&a.at)->sin6_addr);
        a.at.ss_family = static_cast<decltype(a.at.ss_family)>(wanted);
        a.size = wanted == AF_INET ? sizeof(sockaddr_in) : sizeof(sockaddr_in6);
#if defined(__APPLE__) || defined(__FreeBSD__)
        a.at.ss_len = static_cast<decltype(a.at.ss_len)>(a.size);
#endif
        if (name.empty())
            return reply(0, a.view());   // (any address: all zeros)
        if (wanted == AF_INET && (name == "<broadcast>" || name == "255.255.255.255")) {
            std::memset(where, 0xff, 4);
            return reply(0, a.view());
        }
        if (inet_pton(wanted, name.c_str(), where) == 1)
            return reply(0, a.view());
    }
    addrinfo hints{};
    hints.ai_family = wanted;
    addrinfo* found = nullptr;
    Resolved r;
    {
        const threading::Blocked waiting;
        r = resolved(::getaddrinfo(name.c_str(), nullptr, &hints, &found));
    }
    if (r.error != 0)
        return gai_failed(r);
    a.size = static_cast<Length>(std::min<std::size_t>(found->ai_addrlen, sizeof a.at));
    std::memcpy(&a.at, found->ai_addr, static_cast<std::size_t>(a.size));
    freeaddrinfo(found);
    return reply(0, a.view());
}

// data: for each address five numbers of 32 bits (the family, the type, the protocol, the lengths of the name and of the
// address), the name, the address
Any getaddrinfo(const bytes& host, bool any_host, const bytes& port, bool any_port, Int family, Int type, Int proto, Int flags)
{
    start();
    const std::string h(host.view()), p(port.view());
    addrinfo hints{};
    hints.ai_family = c_int(family);
    hints.ai_socktype = c_int(type);
    hints.ai_protocol = c_int(proto);
    hints.ai_flags = c_int(flags);
    addrinfo* found = nullptr;
    Resolved r;
    {
        const threading::Blocked waiting;
        r = resolved(::getaddrinfo(any_host ? nullptr : h.c_str(), any_port ? nullptr : p.c_str(), &hints, &found));
    }
    if (r.error != 0)
        return gai_failed(r);
    std::string all;
    for (const addrinfo* a = found; a != nullptr; a = a->ai_next) {
        const std::string_view name = a->ai_canonname != nullptr ? std::string_view(a->ai_canonname) : std::string_view();
        for (const std::int64_t n : {static_cast<std::int64_t>(a->ai_family), static_cast<std::int64_t>(a->ai_socktype), static_cast<std::int64_t>(a->ai_protocol),
                                     static_cast<std::int64_t>(name.size()), static_cast<std::int64_t>(a->ai_addrlen)})
            put(all, static_cast<std::int32_t>(n));
        all.append(name).append(reinterpret_cast<const char*>(a->ai_addr), static_cast<std::size_t>(a->ai_addrlen));
    }
    freeaddrinfo(found);
    return reply(0, all);
}

// data: the host, a zero byte, the service
Any getnameinfo(const bytes& address, Int flags)
{
    start();
    Address a(address);
    char host[NI_MAXHOST] = "", service[NI_MAXSERV] = "";
    Resolved r;
    {
        const threading::Blocked waiting;
        r = resolved(::getnameinfo(a.get(), a.size, host, sizeof host, service, sizeof service, c_int(flags)));
    }
    if (r.error != 0)
        return gai_failed(r);
    return reply(0, std::string(host) + '\0' + service);
}

// gethostbyname_ex() of an IPv4 address or a name, and gethostbyaddr(): data: the name, the aliases, an empty one, the addresses, each ended by
// a zero byte. A failure is herror's number.
Any host_entry(const bytes& address, const bytes& given, bool by_address)
{
    start();
    Address a(address);
    const std::string name(given.view());
    std::string all;
    int error = 0;
    {
        const threading::Blocked waiting;
        static std::mutex one;   // (the system's function has one answer for all threads)
        const std::lock_guard<std::mutex> hold(one);
        const bool four = a.family() == AF_INET;
        const void* const where = four ? static_cast<const void*>(&reinterpret_cast<sockaddr_in*>(&a.at)->sin_addr)
                                       : static_cast<const void*>(&reinterpret_cast<sockaddr_in6*>(&a.at)->sin6_addr);
        const hostent* const h = by_address ? gethostbyaddr(static_cast<const char*>(where), four ? 4 : 16, a.family()) : gethostbyname(name.c_str());
        if (h == nullptr)
#if defined(_WIN32)
            error = WSAGetLastError();
#else
            error = h_errno;
#endif
        else {
            all.append(h->h_name).push_back('\0');
            for (char** p = h->h_aliases; p != nullptr && *p != nullptr; ++p)
                all.append(*p).push_back('\0');
            all.push_back('\0');
            for (char** p = h->h_addr_list; *p != nullptr; ++p) {
                char text[INET6_ADDRSTRLEN] = "";
                (void)inet_ntop(h->h_addrtype, *p, text, sizeof text);
                all.append(text).push_back('\0');
            }
        }
    }
    if (error != 0)
#if defined(_WIN32)
        return reply(error, {}, gai_text(error), no_handle, true);
#else
        return reply(error, {}, hstrerror(error), no_handle, true);
#endif
    return reply(0, all);
}

Any hostname()
{
    start();
    char text[1025] = "";
    if (::gethostname(text, sizeof text - 1) != 0)
        return reply(failed(last_error()));
    return reply(0, std::string_view(text));
}

// The port of a service, -1 where there is none; an empty protocol is any
Int service_port(const bytes& name, const bytes& protocol)
{
    start();
    const std::string n(name.view()), p(protocol.view());
    const threading::Blocked waiting;
    static std::mutex one;
    const std::lock_guard<std::mutex> hold(one);
    const servent* const s = getservbyname(n.c_str(), p.empty() ? nullptr : p.c_str());
    return Int(s == nullptr ? -1 : static_cast<std::int64_t>(ntohs(static_cast<std::uint16_t>(s->s_port))));
}
bytes service_name(Int port, const bytes& protocol)
{
    start();
    const std::string p(protocol.view());
    std::string found;
    {
        const threading::Blocked waiting;
        static std::mutex one;
        const std::lock_guard<std::mutex> hold(one);
        const servent* const s = getservbyport(htons(static_cast<std::uint16_t>(port.value())), p.empty() ? nullptr : p.c_str());
        if (s != nullptr)
            found = s->s_name;
    }
    return bytes(std::string_view(found));
}
Int protocol_number(const bytes& name)
{
    start();
    const std::string n(name.view());
    const threading::Blocked waiting;
    static std::mutex one;
    const std::lock_guard<std::mutex> hold(one);
    const protoent* const p = getprotobyname(n.c_str());
    return Int(p == nullptr ? -1 : static_cast<std::int64_t>(p->p_proto));
}

// left: 1, or 0 where the text is no address, or an error
Any pton(Int family, const bytes& text)
{
    start();
    const std::string t(text.view());
    char packed[16];
    const int r = inet_pton(c_int(family), t.c_str(), packed);
    if (r < 0)
        return reply(failed(last_error()));
    return reply(r, std::string_view(packed, r == 1 ? (c_int(family) == AF_INET ? 4U : 16U) : 0U));
}
str ntop(Int family, const bytes& packed)
{
    char text[INET6_ADDRSTRLEN] = "";
    (void)inet_ntop(c_int(family), packed.view().data(), text, sizeof text);
    return str(std::string_view(text));
}
// The four bytes, or none
bytes aton(const bytes& text)
{
    const std::string t(text.view());
    in_addr a{};
#if defined(_WIN32)
    a.s_addr = inet_addr(t.c_str());
    if (a.s_addr == INADDR_NONE && t != "255.255.255.255")
        return bytes{};
#else
    if (inet_aton(t.c_str(), &a) == 0)
        return bytes{};
#endif
    return bytes(std::string_view(reinterpret_cast<const char*>(&a), 4));
}

// data: for each interface its number in 32 bits, its name, a zero byte
Any interfaces()
{
    std::string all;
#if defined(_WIN32)
    for (NET_IFINDEX i = 1; i < 256; ++i) {
        char text[IF_NAMESIZE + 1];
        if (if_indextoname(i, text) != nullptr) {
            put(all, static_cast<std::int32_t>(i));
            all.append(text).push_back('\0');
        }
    }
#else
    struct if_nameindex* const found = ::if_nameindex();
    if (found == nullptr)
        return reply(failed(errno));
    for (const struct if_nameindex* p = found; p->if_index != 0 && p->if_name != nullptr; ++p) {
        put(all, static_cast<std::int32_t>(p->if_index));
        all.append(p->if_name).push_back('\0');
    }
    if_freenameindex(found);
#endif
    return reply(0, all);
}
Int interface_number(const bytes& name)
{
    const std::string n(name.view());
    return Int(static_cast<std::int64_t>(if_nametoindex(n.c_str())));
}
Any interface_name(Int number)
{
    char text[IF_NAMESIZE + 1] = "";
    if (if_indextoname(static_cast<unsigned>(number.value()), text) == nullptr)
        return reply(failed(errno));
    return reply(0, std::string_view(text));
}

}  // namespace snakehead::socket
