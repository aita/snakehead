// SPDX-License-Identifier: MIT
// shvm: the register VM on a desktop. `shvm IMAGE [ARG...]` runs an image `snakehead vm` compiled
// (its sys.argv the image's path and the arguments);
// `shvm --repl` is the REPL's device side on stdin and stdout (snakehead repl starts it).
#include <cstdio>
#include <cstring>
#include <vector>

#include "vm.hpp"
#if defined(SNAKEHEAD_VM_MODULES)
#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"
import snakehead;
#else
#include "snakehead/snakehead.hpp"
#endif

namespace {
bool read_stdin(void*, std::uint8_t* buf, std::size_t n)
{
    return std::fread(buf, 1, n, stdin) == n;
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
    if (argc == 2 && std::strcmp(argv[1], "--repl") == 0) {
        // the prompt's sys.argv is CPython's: no script, no arguments
        snakehead::list<snakehead::str> none;
        none.append(snakehead::str(""));
        snakehead::sys::argv = none;
        snakehead::vm::repl(read_stdin, nullptr);
        return;
    }
    if (argc < 2) {
        std::fputs("usage: shvm IMAGE [ARG...] | shvm --repl\n", stderr);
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
