// SPDX-License-Identifier: MIT
// shvm: the register VM on a desktop. `shvm IMAGE [ARG...]` runs an image `snakehead build --vm` compiled
// (its sys.argv the image's path and the arguments);
// `shvm --repl [ARG...]` is the REPL's device side on stdin and stdout (snakehead repl starts it),
// its sys.argv the arguments. An executable with an image attached (attached.hpp: snakehead build
// --vm --standalone) runs that, and all its arguments are the program's.
#include <cerrno>
#include <csignal>
#include <cstring>
#include <string>
#include <string_view>
#include <vector>

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <fcntl.h>
#include <io.h>
#else
#include <unistd.h>
#endif

#include "vm.hpp"
#if defined(SNAKEHEAD_VM_MODULES)
#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"
import snakehead;
#else
#include "snakehead/snakehead.hpp"
#endif
#include "vm_host.hpp"
#include "attached.hpp"
#if SNAKEHEAD_VM_STD
#include "std_so.hpp"
#endif
#if SNAKEHEAD_VM_BORDER
#include "border.hpp"
#endif
#include "../src/files.hpp"

namespace {
using snakehead::Stream;

// The file whose name is argument k: as sys.argv has it, on Windows (main's own argv is in the
// system's code page, which has not every character); its descriptor, or -1
int open_argument(char** argv, int k)
{
#if defined(_WIN32)
    const std::string name(snakehead::sys::argv[snakehead::Int(k)].view());
    const int n = MultiByteToWideChar(CP_UTF8, 0, name.c_str(), -1, nullptr, 0);
    std::vector<wchar_t> wide(static_cast<std::size_t>(n > 0 ? n : 1));
    MultiByteToWideChar(CP_UTF8, 0, name.c_str(), -1, wide.data(), n);
    return snakehead::detail::open_file(wide.data());
#else
    return snakehead::detail::open_file(argv[k], false);
#endif
}

// Ctrl-C at the prompt is the host's, which has the terminal: this process, in the same group,
// gets the signal too, and takes it only while a chunk runs.
// (A program's second Ctrl-C ends it where the first still waits for a safe point: here it would end
// the session.)
void take_ctrl_c(bool take)
{
#if defined(_WIN32)
    [[maybe_unused]] static const BOOL installed = SetConsoleCtrlHandler([](DWORD event) -> BOOL {
        if (event != CTRL_C_EVENT)
            return FALSE;
        snakehead::request_interrupt();
        return TRUE;
    }, TRUE);
    SetConsoleCtrlHandler(nullptr, take ? FALSE : TRUE);
#else
    std::signal(SIGINT, take ? [](int) { snakehead::request_interrupt(); } : SIG_IGN);
#endif
    // (one that came as the last chunk ended is not the next one's)
    snakehead::detail::interrupt_state.fetch_and(~snakehead::detail::interrupt_requested, std::memory_order_relaxed);
}

bool read_stdin(void*, std::uint8_t* buf, std::size_t n)
{
    take_ctrl_c(false);
    const bool got = snakehead::detail::read_bytes(0, buf, n) == n;
    take_ctrl_c(true);
    return got;
}
}  // namespace

#if SNAKEHEAD_VM_BORDER
// (a program's image has the standard modules' in it: this is asked by programs compiled to C++ alone)
const std::uint8_t* snakehead::vm::border::standard_image(std::size_t* size) { return *size = 0, nullptr; }
#endif

namespace {
int status = 0;
int g_argc;
char** g_argv;
void body();
}  // namespace

#if defined(SNAKEHEAD_VM_EMBEDDED)
// (in a program that has a main of its own, and calls this on a thread of its own or before all else: build.py --embed)
// Its arguments: EXE, [own] of that program's (--as-vm), then shvm's
static int own_arguments = 0;
extern "C" int snakehead_shvm_main(int argc, char** argv, int own)
#else
int main(int argc, char** argv)
#endif
{
#if defined(SNAKEHEAD_VM_EMBEDDED)
    own_arguments = own;
    g_argc = argc - own;
    g_argv = argv + own;
#else
#if SNAKEHEAD_VM_STD
    // (--std FILE before all else: the library of standard modules compiled to C++, which is no argument of the program's)
    if (argc > 2 && std::strcmp(argv[1], "--std") == 0) {
        snakehead::vm::host::std_file = argv[2];
        argv[2] = argv[0];
        argv += 2;
        argc -= 2;
    }
#endif
    g_argc = argc;
    g_argv = argv;
#endif
    if (snakehead::vm::linked.runner != nullptr) {
        const int r = snakehead::vm::linked.runner(body, argc, argv);
        return status != 0 ? status : r;
    }
    snakehead::detail::stand_alone = true;
    snakehead::run_host(body, argc, argv);
    return status;
}

namespace {
// The directory of the image's file, absolute, with a separator at its end: its program's files are there
std::string directory_of(std::string_view name)
{
#if defined(_WIN32)
    const std::size_t slash = name.find_last_of("\\/");
#else
    const std::size_t slash = name.find_last_of('/');
#endif
    std::string dir(name.substr(0, slash == std::string_view::npos ? 0 : slash + 1));
#if defined(_WIN32)
    const std::string given = dir.empty() ? "." : dir;
    wchar_t wide[4096];
    wchar_t full[4096];
    if (MultiByteToWideChar(CP_UTF8, 0, given.c_str(), -1, wide, 4096) == 0)
        return dir;
    const DWORD n = GetFullPathNameW(wide, 4096, full, nullptr);
    char out[3 * 4096];
    if (n == 0 || n >= 4096 || WideCharToMultiByte(CP_UTF8, 0, full, -1, out, sizeof out, nullptr, nullptr) == 0)
        return dir;
    dir = out;
    if (!dir.ends_with('\\') && !dir.ends_with('/'))
        dir += '\\';
    return dir;
#else
    if (dir.starts_with('/'))
        return dir;
    while (dir.starts_with("./"))
        dir.erase(0, 2);
    char here[4096];
    return getcwd(here, sizeof here) != nullptr ? std::string(here) + "/" + dir : dir;
#endif
}

// The image run, or why it is refused, after WHO
void run_image(const char* who, const std::vector<std::uint32_t>& words, std::size_t size)
{
    snakehead::vm::Image* im = nullptr;
    if (const char* err = snakehead::vm::load(reinterpret_cast<const std::uint8_t*>(words.data()), size, &im)) {
        snakehead::write_line(Stream::err, std::string(who) + ": " + err);
        status = 2;
        return;
    }
    snakehead::catch_sigint();   // (Ctrl+C: KeyboardInterrupt at the next safe point, as in a compiled program)
    status = snakehead::vm::run(im);
}

void body()
{
    const int argc = g_argc;
    char** argv = g_argv;
#if defined(SNAKEHEAD_VM_EMBEDDED)
    snakehead::sys::argv = snakehead::sys::argv.slice(snakehead::Int(own_arguments), snakehead::Int(argc + own_arguments));
#endif
    if (const snakehead::vm::Attached a = snakehead::vm::attached_image(); a.any) {
        const char* const who = argc > 0 ? argv[0] : "shvm";
        if (!a.error.empty()) {
            snakehead::write_line(Stream::err, std::string(who) + ": " + a.error);
            status = 2;
            return;
        }
        run_image(who, a.words, a.size);
        return;
    }
    if (argc == 2 && std::strcmp(argv[1], "--version") == 0) {
        snakehead::write_line(Stream::out, "shvm: images of version " + std::to_string(snakehead::vm::image_version));
        return;
    }
    if (argc >= 2 && std::strcmp(argv[1], "--repl") == 0) {
#if defined(_WIN32)
        _setmode(0, _O_BINARY);   // (images come on it)
#endif
        // (sys.argv: what comes after, the file the host runs first and its arguments; else [''], as CPython's)
        snakehead::list<snakehead::str> args = snakehead::sys::argv.slice(snakehead::Int(2), snakehead::Int(argc));
        if (argc == 2)
            args.append(snakehead::str(""));
        snakehead::sys::argv = args;
        snakehead::vm::repl(read_stdin, nullptr, " signal lines");
        return;
    }
    if (argc < 2) {
        snakehead::write_line(Stream::err, "usage: shvm IMAGE [ARG...] | shvm --repl [ARG...] | shvm --version");
        status = 2;
        return;
    }
    // (--verify NAME IMAGE: whether a program would load the image as the module NAME; for the tests)
    const bool verify = argc == 4 && std::strcmp(argv[1], "--verify") == 0;
    const int at = verify ? 3 : 1;
    const int f = open_argument(argv, at);
    if (f < 0) {
        snakehead::write_line(Stream::err, std::string(argv[at]) + ": " + std::strerror(errno));
        status = 2;
        return;
    }
    std::vector<std::uint32_t> buf;
    const std::string bytes = snakehead::detail::read_rest(f);
    snakehead::detail::close_file(f);
    buf.resize((bytes.size() + 3) / 4);
    std::memcpy(buf.data(), bytes.data(), bytes.size());
    if (verify) {
        const std::string why = snakehead::vm::verify(reinterpret_cast<const std::uint8_t*>(buf.data()), bytes.size(), argv[2]);
        snakehead::write_line(Stream::out, why.empty() ? "ok" : why);
        status = why.empty() ? 0 : 1;
        return;
    }
    snakehead::sys::argv = snakehead::sys::argv.slice(snakehead::Int(1), snakehead::Int(argc));
    snakehead::set_program_place(directory_of(snakehead::sys::argv[snakehead::Int(0)].view()).c_str());
    run_image("shvm", buf, bytes.size());
}
}  // namespace

#if defined(SNAKEHEAD_VM_EMBEDDED)
#if defined(SNAKEHEAD_VM_WITH_HASHLIB)
#include "../native/hashlib_vm.cpp"
#endif
#endif
