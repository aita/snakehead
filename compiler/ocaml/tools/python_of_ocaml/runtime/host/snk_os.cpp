// SPDX-License-Identifier: MIT
#include "snk_os.hpp"

#include <atomic>
#include <cerrno>
#include <chrono>
#include <csignal>
#include <cstdio>
#include <cstring>
#include <string>
#include <thread>
#include <vector>

#include "snakehead/snakehead.hpp"

#if defined(_WIN32)
#include <windows.h>
#include <io.h>
#else
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <spawn.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <mach-o/dyld.h>
#endif
#endif

namespace snk_os {
namespace {

// The bytes of a text given as Latin-1 (in UTF-8)
std::string bytes_of(std::string_view text)
{
    std::string r;
    r.reserve(text.size());
    for (std::size_t i = 0; i < text.size(); ++i) {
        const auto c = static_cast<unsigned char>(text[i]);
        if (c < 0x80 || i + 1 == text.size())
            r.push_back(static_cast<char>(c));
        else
            r.push_back(static_cast<char>((c & 3) << 6 | (static_cast<unsigned char>(text[++i]) & 0x3f)));
    }
    return r;
}

// A text of a byte each, as Latin-1 (in UTF-8)
std::string latin1_of(std::string_view bytes)
{
    std::string r;
    r.reserve(bytes.size());
    for (const char ch : bytes) {
        const auto c = static_cast<unsigned char>(ch);
        if (c < 0x80)
            r.push_back(ch);
        else {
            r.push_back(static_cast<char>(0xc0 | c >> 6));
            r.push_back(static_cast<char>(0x80 | (c & 0x3f)));
        }
    }
    return r;
}

std::int64_t now_us() noexcept
{
    return std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::system_clock::now().time_since_epoch()).count();
}

// The signals that came and were kept, a bit each
std::atomic<std::uint64_t> came{0};
extern "C" void keep(int s)
{
    came.fetch_or(std::uint64_t{1} << (s & 63));
}

}  // namespace

std::int64_t next_signal() noexcept
{
    for (;;) {
        std::uint64_t all = came.load();
        if (all == 0)
            return 0;
        int s = 0;
        while ((all >> s & 1) == 0)
            ++s;
        if (came.compare_exchange_strong(all, all & ~(std::uint64_t{1} << s)))
            return s;
    }
}

std::int64_t signal_number(std::string_view name) noexcept
{
    if (name == "SIGINT")
        return SIGINT;
    if (name == "SIGTERM")
        return SIGTERM;
#if !defined(_WIN32)
    if (name == "SIGHUP")
        return SIGHUP;
    if (name == "SIGKILL")
        return SIGKILL;
    if (name == "SIGTSTP")
        return SIGTSTP;
    if (name == "SIGWINCH")
        return SIGWINCH;
#else
    if (name == "SIGKILL")
        return 9;
#endif
    return 0;
}

#if !defined(_WIN32)

namespace {
std::vector<std::string> texts(std::string_view all)
{
    std::vector<std::string> r;
    const std::string b = bytes_of(all);
    for (std::size_t at = 0; at < b.size();) {
        const std::size_t end = b.find('\0', at);
        r.push_back(b.substr(at, end - at));
        at = end + 1;
    }
    return r;
}
std::vector<char*> pointers(std::vector<std::string>& of)
{
    std::vector<char*> r;
    for (std::string& s : of)
        r.push_back(s.data());
    r.push_back(nullptr);
    return r;
}
std::int64_t ended(int status) noexcept
{
    if (WIFEXITED(status))
        return 1 + 256 * static_cast<std::int64_t>(WEXITSTATUS(status));
    return 2 + 256 * static_cast<std::int64_t>(WIFSIGNALED(status) ? WTERMSIG(status) : 0);
}
termios kept;
}  // namespace

std::int64_t spawn(std::string_view program, std::string_view arguments, std::string_view environment, std::int64_t input,
                   std::int64_t output, std::int64_t errors) noexcept
{
    std::vector<std::string> args = texts(arguments), env = texts(environment);
    std::vector<char*> argv = pointers(args), envp = pointers(env);
    posix_spawn_file_actions_t files;
    posix_spawn_file_actions_init(&files);
    // (first to where none of the three is overwritten before it is read; what is above 2 is closed as the program begins)
    const int from[3] = {static_cast<int>(input), static_cast<int>(output), static_cast<int>(errors)};
    int aside[3];
    for (int k = 0; k < 3; ++k) {
        aside[k] = fcntl(from[k], F_DUPFD_CLOEXEC, 3);
        posix_spawn_file_actions_adddup2(&files, aside[k], k);
    }
    // (a signal this process ignores or keeps for itself is as it was for the other: ignored ones stay so, as fork and exec have it)
    pid_t pid = 0;
    const int failed = posix_spawnp(&pid, bytes_of(program).c_str(), &files, nullptr, argv.data(), envp.data());
    posix_spawn_file_actions_destroy(&files);
    for (const int fd : aside)
        if (fd >= 0)
            close(fd);
    return failed != 0 ? -static_cast<std::int64_t>(failed) : static_cast<std::int64_t>(pid);
}

std::int64_t wait(std::int64_t process, bool block) noexcept
{
    int status = 0;
    const pid_t r = waitpid(static_cast<pid_t>(process), &status, block ? 0 : WNOHANG);
    return r < 0 ? -static_cast<std::int64_t>(errno) : r == 0 ? 0 : ended(status);
}

void tell_end(std::int64_t process, std::int64_t to) noexcept
{
    std::thread([process, to] {
        // (the signals are the first thread's to take, whose calls they end)
        sigset_t all;
        sigfillset(&all);
        pthread_sigmask(SIG_BLOCK, &all, nullptr);
        std::int64_t r = 0;
        while ((r = wait(process, true)) == -EINTR) {
        }
        char line[64];
        std::snprintf(line, sizeof line, "%lld %d %lld", static_cast<long long>(process), r > 0 && r % 256 == 1 ? static_cast<int>(r / 256) : 255,
                      static_cast<long long>(now_us()));
        std::string record(line);
        record.resize(32, ' ');
        while (write(static_cast<int>(to), record.data(), record.size()) < 0 && (errno == EINTR || errno == EAGAIN))
            if (errno == EAGAIN)
                std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }).detach();
}

std::int64_t kill(std::int64_t process, std::int64_t signal) noexcept
{
    return ::kill(static_cast<pid_t>(process), static_cast<int>(signal)) == 0 ? 0 : -static_cast<std::int64_t>(errno);
}

std::int64_t set_signal(std::int64_t signal, std::int64_t action) noexcept
{
    struct sigaction to {}, was {};
    to.sa_handler = action == 0 ? SIG_DFL : action == 1 ? SIG_IGN : &keep;
    sigemptyset(&to.sa_mask);   // (no SA_RESTART: a call that waits ends, so that the program sees the signal)
    if (sigaction(static_cast<int>(signal), &to, &was) != 0)
        return -static_cast<std::int64_t>(errno);
    return was.sa_handler == SIG_IGN ? 1 : was.sa_handler == &keep ? 2 : 0;
}

std::int64_t lock(std::int64_t file, bool wait) noexcept
{
    return lockf(static_cast<int>(file), wait ? F_LOCK : F_TLOCK, 0) == 0 ? 0 : -static_cast<std::int64_t>(errno);
}

std::int64_t set_nonblock(std::int64_t file) noexcept
{
    const int flags = fcntl(static_cast<int>(file), F_GETFL);
    return flags >= 0 && fcntl(static_cast<int>(file), F_SETFL, flags | O_NONBLOCK) == 0 ? 0 : -static_cast<std::int64_t>(errno);
}

std::int64_t readable(std::int64_t file, double seconds) noexcept
{
    pollfd p{static_cast<int>(file), POLLIN, 0};
    const int r = poll(&p, 1, static_cast<int>(seconds * 1000));
    return r < 0 ? -static_cast<std::int64_t>(errno) : r;
}

std::string_view executable() noexcept
{
    static const std::string path = [] {
        std::string r(4096, '\0');
#if defined(__APPLE__)
        std::uint32_t n = static_cast<std::uint32_t>(r.size());
        r = _NSGetExecutablePath(r.data(), &n) == 0 ? std::string(r.c_str()) : std::string();
#else
        const ssize_t n = readlink("/proc/self/exe", r.data(), r.size());
        r.resize(n > 0 ? static_cast<std::size_t>(n) : 0);
#endif
        return latin1_of(r);
    }();
    return path;
}

namespace {
struct Start {
    void (*entry)();
    int argc;
    char** argv;
    int code;
};
void* begin(void* p)
{
    Start& s = *static_cast<Start*>(p);
    s.code = snakehead::run_main(s.entry, s.argc, s.argv);
    return nullptr;
}
}  // namespace

int run(void (*entry)(), int argc, char** argv, const char*) noexcept
{
    Start s{entry, argc, argv, 1};
    pthread_attr_t with;
    pthread_t thread;
    if (pthread_attr_init(&with) == 0 && pthread_attr_setstacksize(&with, std::size_t{1} << 30) == 0 &&
        pthread_create(&thread, &with, begin, &s) == 0) {
        // (a signal is that thread's, whose calls that wait end by it)
        sigset_t all;
        sigfillset(&all);
        pthread_sigmask(SIG_BLOCK, &all, nullptr);
        pthread_join(thread, nullptr);
    }
    else
        begin(&s);
    return s.code;
}

std::int64_t terminal_size() noexcept
{
    winsize w{};
    return ioctl(STDOUT_FILENO, TIOCGWINSZ, &w) == 0 ? 1000 * static_cast<std::int64_t>(w.ws_row) + w.ws_col : 0;
}
bool keep_terminal() noexcept { return tcgetattr(STDIN_FILENO, &kept) == 0; }
void raw_terminal(bool signals) noexcept
{
    termios t = kept;
    t.c_lflag &= ~static_cast<tcflag_t>(ICANON | ECHO | ISIG);
    if (signals)
        t.c_lflag |= ISIG;
    t.c_iflag &= ~static_cast<tcflag_t>(IXON | ICRNL);
    t.c_cc[VMIN] = 1;
    t.c_cc[VTIME] = 0;
    tcsetattr(STDIN_FILENO, TCSADRAIN, &t);
}
void restore_terminal() noexcept { tcsetattr(STDIN_FILENO, TCSADRAIN, &kept); }

bool console_raw() noexcept { return false; }
void console_restore() noexcept {}
bool console_wait(std::int64_t) noexcept { return false; }
std::string_view console_read() noexcept { return {}; }
void console_signals(bool) noexcept {}
void console_utf8(bool) noexcept {}

#else
#error "snk_os.cpp: Windows is not written yet (docs/design/self-hosting-front.md)"
#endif

}  // namespace snk_os
