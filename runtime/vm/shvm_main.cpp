// SPDX-License-Identifier: MIT
// shvm: the register VM on a desktop. `shvm IMAGE [ARG...]` runs an image `snakehead vm` compiled
// (its sys.argv the image's path and the arguments);
// `shvm --repl [ARG...]` is the REPL's device side on stdin and stdout (snakehead repl starts it),
// its sys.argv the arguments.
#include <csignal>
#include <cstdio>
#include <cstring>
#include <vector>

#if defined(_WIN32)
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#endif

#include "vm.hpp"
#if defined(SNAKEHEAD_VM_MODULES)
#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"
import snakehead;
#else
#include "snakehead/snakehead.hpp"
#endif

namespace {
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
    const bool got = std::fread(buf, 1, n, stdin) == n;
    take_ctrl_c(true);
    return got;
}
}  // namespace

int status = 0;
int g_argc;
char** g_argv;
void body();

// build(runner=...): the host's function, which the glue defines, runs the body (it makes what
// the program reads of the host first, as the C++ path's generated main hands it the entry)
[[gnu::weak]] int snakehead_vm_runner(void (*body)(), int argc, char** argv);

int main(int argc, char** argv)
{
    g_argc = argc;
    g_argv = argv;
    if (snakehead_vm_runner != nullptr) {
        const int r = snakehead_vm_runner(body, argc, argv);
        return status != 0 ? status : r;
    }
    snakehead::detail::stand_alone = true;
    snakehead::run_host(body, argc, argv);
    return status;
}

void body()
{
    const int argc = g_argc;
    char** argv = g_argv;
    if (argc >= 2 && std::strcmp(argv[1], "--repl") == 0) {
        // (sys.argv: what comes after, the file the host runs first and its arguments; else [''], as CPython's)
        snakehead::list<snakehead::str> args;
        for (int i = 2; i < argc; i++)
            args.append(snakehead::str(argv[i]));
        if (argc == 2)
            args.append(snakehead::str(""));
        snakehead::sys::argv = args;
        snakehead::vm::repl(read_stdin, nullptr, " signal lines");
        return;
    }
    if (argc < 2) {
        std::fputs("usage: shvm IMAGE [ARG...] | shvm --repl [ARG...]\n", stderr);
        status = 2;
        return;
    }
    std::FILE* f = std::fopen(argv[1], "rb");
    if (f == nullptr) {
        std::perror(argv[1]);
        status = 2;
        return;
    }
    std::vector<std::uint32_t> buf;
    std::vector<std::uint8_t> bytes;
    std::uint8_t chunk[4096];
    std::size_t n;
    while ((n = std::fread(chunk, 1, sizeof chunk, f)) > 0)
        bytes.insert(bytes.end(), chunk, chunk + n);
    std::fclose(f);
    buf.resize((bytes.size() + 3) / 4);
    std::memcpy(buf.data(), bytes.data(), bytes.size());
    snakehead::vm::Image* im = nullptr;
    if (const char* err = snakehead::vm::load(reinterpret_cast<const std::uint8_t*>(buf.data()), bytes.size(), &im)) {
        std::fprintf(stderr, "shvm: %s\n", err);
        status = 2;
        return;
    }
    snakehead::list<snakehead::str> args;
    for (int i = 1; i < argc; i++)
        args.append(snakehead::str(argv[i]));
    snakehead::sys::argv = args;
    status = snakehead::vm::run(im);
}
