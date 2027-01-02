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
#if !defined(NOMINMAX)
#define NOMINMAX
#endif
#include <windows.h>
#include <io.h>
#include <algorithm>
#include <map>
#include <mutex>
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

#if defined(SNK_OS_WITH_VM)
extern "C" int snakehead_shvm_main(int argc, char** argv, int own);   // (runtime/vm/shvm_main.cpp, by runtime/vm/build.py --embed)
#endif

namespace snk_os {
namespace {
// The collector waits for more garbage than in other programs: a compiler keeps much of what it makes, and ends soon. (Measured:
// docs/design/self-hosting-front.md, "Time and memory")
void wait_longer() noexcept
{
    snakehead::gc::Settings s = snakehead::gc::settings();
    s.small_heap_wait = std::uint64_t{256} << 20;
    snakehead::gc::set_settings(s);
}

// Runs the register VM where the arguments are its: EXE --as-vm IMAGE..., or a link to EXE that is named shvm
bool as_vm([[maybe_unused]] int argc, [[maybe_unused]] char** argv, [[maybe_unused]] int& code)
{
#if defined(SNK_OS_WITH_VM)
    const std::string_view name = argc > 0 ? argv[0] : "";
    const std::string_view last = name.substr(name.find_last_of("/\\") + 1);
    const int own = argc > 1 && std::strcmp(argv[1], "--as-vm") == 0 ? 1 : last == "shvm" || last == "shvm.exe" ? 0 : -1;
    if (own >= 0) {
        code = snakehead_shvm_main(argc, argv, own);
        return true;
    }
#endif
    return false;
}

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

std::int64_t wait_any() noexcept
{
    int status = 0;
    const pid_t r = waitpid(-1, &status, 0);
    return r < 0 ? -static_cast<std::int64_t>(errno) : 65536 * static_cast<std::int64_t>(r) + ended(status);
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

std::int64_t dup2(std::int64_t file, std::int64_t onto) noexcept
{
    return ::dup2(static_cast<int>(file), static_cast<int>(onto)) < 0 ? -static_cast<std::int64_t>(errno) : 0;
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
#if defined(SNAKEHEAD_NO_INTERRUPT_CHECKS)
// Built with interrupt-checks = false the program never looks whether a Ctrl-C came, which run_main has the runtime keep for
// it: the signal does what it did before (it ends the process, as the OCaml's).
struct sigaction sigint_before;
void (*program)();
void with_sigint()
{
    sigaction(SIGINT, &sigint_before, nullptr);
    program();
}
#endif
void* begin(void* p)
{
    Start& s = *static_cast<Start*>(p);
#if defined(SNAKEHEAD_NO_INTERRUPT_CHECKS)
    sigaction(SIGINT, nullptr, &sigint_before);
    program = s.entry;
    s.entry = with_sigint;
#endif
    wait_longer();
    s.code = snakehead::run_main(s.entry, s.argc, s.argv);
    return nullptr;
}
}  // namespace

int run(void (*entry)(), int argc, char** argv, const char*) noexcept
{
    Start s{entry, argc, argv, 1};
    if (as_vm(argc, argv, s.code))
        return s.code;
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

namespace {
// The error of the last call of Windows, as an errno less its sign
std::int64_t failed(DWORD error = GetLastError()) noexcept
{
    switch (error) {
    case ERROR_FILE_NOT_FOUND:
    case ERROR_PATH_NOT_FOUND:
        return -ENOENT;
    case ERROR_ACCESS_DENIED:
    case ERROR_SHARING_VIOLATION:
        return -EACCES;
    case ERROR_LOCK_VIOLATION:
        return -EAGAIN;
    case ERROR_INVALID_PARAMETER:
    case ERROR_INVALID_HANDLE:
        return -EINVAL;
    default:
        return -EIO;
    }
}

std::wstring wide(std::string_view text)
{
    const int n = MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
    std::wstring r(static_cast<std::size_t>(n), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), r.data(), n);
    return r;
}

std::string utf8(std::wstring_view text)
{
    const int n = WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0, nullptr, nullptr);
    std::string r(static_cast<std::size_t>(n), '\0');
    WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), r.data(), n, nullptr, nullptr);
    return r;
}

// An argument as a program's start takes its line apart (CommandLineToArgvW): in quotes where it has a blank or a quote,
// a quote after a backslash, and each backslash before a quote twice
void add_argument(std::wstring& line, const std::wstring& a)
{
    if (!line.empty())
        line.push_back(L' ');
    if (!a.empty() && a.find_first_of(L" \t\n\v\"") == std::wstring::npos) {
        line += a;
        return;
    }
    line.push_back(L'"');
    std::size_t slashes = 0;
    for (const wchar_t c : a) {
        if (c == L'\\') {
            ++slashes;
            continue;
        }
        line.append(c == L'"' ? 2 * slashes + 1 : slashes, L'\\');
        slashes = 0;
        line.push_back(c);
    }
    line.append(2 * slashes, L'\\');
    line.push_back(L'"');
}

HANDLE handle_of(std::int64_t file) noexcept
{
    return reinterpret_cast<HANDLE>(_get_osfhandle(static_cast<int>(file)));
}

// The processes started and not waited for yet: a number is another process's once its handle is closed
std::mutex of_children;
std::map<std::int64_t, HANDLE> children;

HANDLE child(std::int64_t process, bool take)
{
    const std::lock_guard<std::mutex> held(of_children);
    const auto it = children.find(process);
    if (it == children.end())
        return nullptr;
    const HANDLE h = it->second;
    if (take)
        children.erase(it);
    return h;
}

// What SIGINT does (set_signal): Ctrl-C comes on a thread of its own
std::atomic<int> interrupt{0};
BOOL WINAPI on_control(DWORD what)
{
    if (what != CTRL_C_EVENT || interrupt.load() == 0)
        return FALSE;
    if (interrupt.load() == 2)
        came.fetch_or(std::uint64_t{1} << SIGINT);
    return TRUE;
}

DWORD saved_in, saved_out;
UINT saved_cp;

// Whether the console's next events have a character ReadConsoleW gives; those before it that have none (a key let go, the
// mouse, the focus, a new size) are taken out, since they too end a wait for the console, and ReadConsoleW would then wait
// for a key
bool character_waits(HANDLE in) noexcept
{
    INPUT_RECORD r;
    DWORD n = 0;
    while (PeekConsoleInputW(in, &r, 1, &n) && n == 1) {
        if (r.EventType == KEY_EVENT && r.Event.KeyEvent.uChar.UnicodeChar != 0 &&
            (r.Event.KeyEvent.bKeyDown || r.Event.KeyEvent.wVirtualKeyCode == VK_MENU))   // (Alt and digits: given as Alt goes up)
            return true;
        if (!ReadConsoleInputW(in, &r, 1, &n))
            return false;
    }
    return false;
}
}  // namespace

std::int64_t spawn(std::string_view program, std::string_view arguments, std::string_view environment, std::int64_t input,
                   std::int64_t output, std::int64_t errors) noexcept
{
    const std::wstring name = wide(bytes_of(program));
    // (looked for in PATH, with .exe where it has no extension; a path is as it is)
    std::wstring path(32768, L'\0');
    const DWORD n = SearchPathW(nullptr, name.c_str(), L".exe", static_cast<DWORD>(path.size()), path.data(), nullptr);
    if (n == 0 || n >= path.size())
        return -ENOENT;
    path.resize(n);
    std::wstring line;
    const std::vector<std::string> given_arguments = texts(arguments);
    // (cmd.exe /c: what it reads by rules of its own is given as it is, ocaml_rt's filename_quote_command)
    const bool shell = given_arguments.size() == 3 && given_arguments[0] == "cmd.exe" && given_arguments[1] == "/c";
    if (shell)
        line = L"cmd.exe /c " + wide(given_arguments[2]);
    else
        for (const std::string& a : given_arguments)
            add_argument(line, wide(a));
    // (sorted without regard to case, as Windows has it)
    std::vector<std::wstring> variables;
    for (const std::string& v : texts(environment))
        variables.push_back(wide(v));
    std::sort(variables.begin(), variables.end(), [](const std::wstring& a, const std::wstring& b) { return _wcsicmp(a.c_str(), b.c_str()) < 0; });
    std::wstring block;
    for (const std::wstring& v : variables)
        block.append(v).push_back(L'\0');
    block.push_back(L'\0');
    // (these three alone are the process's, each a copy that can be inherited)
    HANDLE given[3] = {handle_of(input), handle_of(output), handle_of(errors)}, own[3] = {};
    for (int k = 0; k < 3; ++k)
        DuplicateHandle(GetCurrentProcess(), given[k], GetCurrentProcess(), &own[k], 0, TRUE, DUPLICATE_SAME_ACCESS);
    std::vector<HANDLE> inherited;
    for (const HANDLE h : own)
        if (h != nullptr)
            inherited.push_back(h);
    SIZE_T size = 0;
    InitializeProcThreadAttributeList(nullptr, 1, 0, &size);
    std::vector<char> room(size);
    STARTUPINFOEXW start{};
    start.StartupInfo.cb = sizeof start;
    start.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
    start.StartupInfo.hStdInput = own[0];
    start.StartupInfo.hStdOutput = own[1];
    start.StartupInfo.hStdError = own[2];
    start.lpAttributeList = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(room.data());
    PROCESS_INFORMATION made{};
    std::int64_t r = 0;
    if (!InitializeProcThreadAttributeList(start.lpAttributeList, 1, 0, &size))
        r = failed();
    else {
        if (!UpdateProcThreadAttribute(start.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, inherited.data(), inherited.size() * sizeof(HANDLE), nullptr, nullptr) ||
            !CreateProcessW(path.c_str(), line.data(), nullptr, nullptr, TRUE, CREATE_UNICODE_ENVIRONMENT | EXTENDED_STARTUPINFO_PRESENT, block.data(), nullptr, &start.StartupInfo, &made))
            r = failed();
        DeleteProcThreadAttributeList(start.lpAttributeList);
    }
    for (const HANDLE h : inherited)
        CloseHandle(h);
    if (r != 0)
        return r;
    CloseHandle(made.hThread);
    const std::lock_guard<std::mutex> held(of_children);
    children[made.dwProcessId] = made.hProcess;
    return made.dwProcessId;
}

std::int64_t wait(std::int64_t process, bool block) noexcept
{
    const HANDLE h = child(process, false);
    if (h == nullptr)
        return -ECHILD;
    // (a while at a time: a Ctrl-C that the program keeps ends the wait, as a signal does elsewhere)
    for (;;) {
        const DWORD r = WaitForSingleObject(h, block ? 100 : 0);
        if (r == WAIT_OBJECT_0)
            break;
        if (r != WAIT_TIMEOUT)
            return failed();
        if (!block)
            return 0;
        if (came.load() != 0)
            return -EINTR;
    }
    DWORD code = 0;
    GetExitCodeProcess(h, &code);
    child(process, true);
    CloseHandle(h);
    return 1 + 256 * static_cast<std::int64_t>(code);
}

std::int64_t wait_any() noexcept
{
    // (each asked in turn: WaitForMultipleObjects takes no more than 64)
    for (;;) {
        std::vector<std::int64_t> all;
        {
            const std::lock_guard<std::mutex> held(of_children);
            for (const auto& c : children)
                all.push_back(c.first);
        }
        if (all.empty())
            return -ECHILD;
        for (const std::int64_t p : all)
            if (const std::int64_t r = wait(p, false); r != 0)
                return r < 0 ? r : 65536 * p + (r & 65535);
        if (came.load() != 0)
            return -EINTR;
        Sleep(5);
    }
}

void tell_end(std::int64_t process, std::int64_t to) noexcept
{
    const HANDLE h = child(process, true);
    std::thread([process, to, h] {
        DWORD code = 255;
        if (h != nullptr) {
            WaitForSingleObject(h, INFINITE);
            GetExitCodeProcess(h, &code);
            CloseHandle(h);
        }
        char line[64];
        std::snprintf(line, sizeof line, "%lld %lu %lld", static_cast<long long>(process), static_cast<unsigned long>(code), static_cast<long long>(now_us()));
        std::string record(line);
        record.resize(32, ' ');
        _write(static_cast<int>(to), record.data(), 32);
    }).detach();
}

std::int64_t kill(std::int64_t process, std::int64_t signal) noexcept
{
    if (signal != 9)
        return -EINVAL;
    const HANDLE h = OpenProcess(PROCESS_TERMINATE, FALSE, static_cast<DWORD>(process));
    if (h == nullptr)
        return failed();
    const std::int64_t r = TerminateProcess(h, 1) ? 0 : failed();
    CloseHandle(h);
    return r;
}

std::int64_t set_signal(std::int64_t signal, std::int64_t action) noexcept
{
    if (signal != SIGINT)
        return -EINVAL;
    static const BOOL installed = SetConsoleCtrlHandler(on_control, TRUE);
    (void)installed;
    return interrupt.exchange(static_cast<int>(action));
}

std::int64_t dup2(std::int64_t file, std::int64_t onto) noexcept
{
    return _dup2(static_cast<int>(file), static_cast<int>(onto)) < 0 ? -static_cast<std::int64_t>(errno) : 0;
}

std::int64_t lock(std::int64_t file, bool wait) noexcept
{
    OVERLAPPED at{};
    return LockFileEx(handle_of(file), LOCKFILE_EXCLUSIVE_LOCK | (wait ? 0 : LOCKFILE_FAIL_IMMEDIATELY), 0, MAXDWORD, MAXDWORD, &at) ? 0 : failed();
}

// (a pipe's reader asks readable() first: nothing to set)
std::int64_t set_nonblock(std::int64_t) noexcept { return 0; }

std::int64_t readable(std::int64_t file, double seconds) noexcept
{
    const HANDLE h = handle_of(file);
    if (GetFileType(h) != FILE_TYPE_PIPE)
        return 1;
    const ULONGLONG until = GetTickCount64() + static_cast<ULONGLONG>(seconds * 1000);
    for (;;) {
        DWORD there = 0;
        // (a pipe whose writer is gone: a read says so)
        if (!PeekNamedPipe(h, nullptr, 0, nullptr, &there, nullptr) || there > 0)
            return 1;
        if (GetTickCount64() >= until)
            return 0;
        Sleep(1);
    }
}

std::string_view executable() noexcept
{
    static const std::string path = [] {
        std::wstring r(32768, L'\0');
        r.resize(GetModuleFileNameW(nullptr, r.data(), static_cast<DWORD>(r.size())));
        return latin1_of(utf8(r));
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
DWORD WINAPI begin(void* p)
{
    Start& s = *static_cast<Start*>(p);
    wait_longer();
    s.code = snakehead::run_main(s.entry, s.argc, s.argv);
    return 0;
}
}  // namespace

int run(void (*entry)(), int argc, char** argv, const char*) noexcept
{
    Start s{entry, argc, argv, 1};
    if (as_vm(argc, argv, s.code))
        return s.code;
    const HANDLE thread = CreateThread(nullptr, std::size_t{1} << 30, begin, &s, STACK_SIZE_PARAM_IS_A_RESERVATION, nullptr);
    if (thread == nullptr)
        begin(&s);
    else {
        WaitForSingleObject(thread, INFINITE);
        CloseHandle(thread);
    }
    return s.code;
}

std::int64_t terminal_size() noexcept
{
    CONSOLE_SCREEN_BUFFER_INFO info;
    if (!GetConsoleScreenBufferInfo(GetStdHandle(STD_OUTPUT_HANDLE), &info))
        return 0;
    return 1000 * static_cast<std::int64_t>(info.srWindow.Bottom - info.srWindow.Top + 1) + (info.srWindow.Right - info.srWindow.Left + 1);
}
bool keep_terminal() noexcept { return false; }
void raw_terminal(bool) noexcept {}
void restore_terminal() noexcept {}

bool console_raw() noexcept
{
    const HANDLE in = GetStdHandle(STD_INPUT_HANDLE), out = GetStdHandle(STD_OUTPUT_HANDLE);
    if (!GetConsoleMode(in, &saved_in) || !GetConsoleMode(out, &saved_out))
        return false;
    if (!SetConsoleMode(out, saved_out | ENABLE_PROCESSED_OUTPUT | ENABLE_VIRTUAL_TERMINAL_PROCESSING))
        return false;
    if (!SetConsoleMode(in, ENABLE_VIRTUAL_TERMINAL_INPUT)) {
        SetConsoleMode(out, saved_out);
        return false;
    }
    return true;
}
void console_restore() noexcept
{
    SetConsoleMode(GetStdHandle(STD_INPUT_HANDLE), saved_in);
    SetConsoleMode(GetStdHandle(STD_OUTPUT_HANDLE), saved_out);
}
bool console_wait(std::int64_t milliseconds) noexcept
{
    const HANDLE in = GetStdHandle(STD_INPUT_HANDLE);
    const ULONGLONG until = GetTickCount64() + static_cast<ULONGLONG>(milliseconds);
    for (;;) {
        if (character_waits(in))
            return true;
        const ULONGLONG now = GetTickCount64();
        if (now >= until || WaitForSingleObject(in, static_cast<DWORD>(until - now)) != WAIT_OBJECT_0)
            return false;
    }
}
std::string_view console_read() noexcept
{
    static WCHAR half;   // the first half of a character whose second has not come yet
    static std::string typed;
    WCHAR text[257];
    DWORD got = 0;
    int n = 0;
    do {   // (again where all that came is such a half: "" would say that the input has ended)
        n = 0;
        if (half != 0)
            text[n++] = half;
        half = 0;
        if (!ReadConsoleW(GetStdHandle(STD_INPUT_HANDLE), text + n, 256, &got, nullptr) || got == 0)
            return {};
        n += static_cast<int>(got);
        if (text[n - 1] >= 0xD800 && text[n - 1] < 0xDC00)
            half = text[--n];
    } while (n == 0);
    // (as every text that may hold any byte)
    typed = latin1_of(utf8(std::wstring_view(text, static_cast<std::size_t>(n))));
    return typed;
}
void console_signals(bool on) noexcept
{
    SetConsoleMode(GetStdHandle(STD_INPUT_HANDLE), ENABLE_VIRTUAL_TERMINAL_INPUT | (on ? ENABLE_PROCESSED_INPUT : 0));
}
void console_utf8(bool on) noexcept
{
    if (on) {
        saved_cp = GetConsoleOutputCP();
        SetConsoleOutputCP(CP_UTF8);
    } else if (saved_cp != 0)
        SetConsoleOutputCP(saved_cp);
}

#endif

bool vm_inside() noexcept
{
#if defined(SNK_OS_WITH_VM)
    return true;
#else
    return false;
#endif
}
}  // namespace snk_os
