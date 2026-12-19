// SPDX-License-Identifier: MIT
// The register VM as a board's program (runtime/mcu/build.py --vm): the REPL's device side
// over the board's serial line. `snakehead repl --device CMD` talks to it: each chunk comes as
// "SHRP", its length and its image; the VM runs it and answers with its output, then "\x1e" and
// the status (runtime/vm/vm.hpp). The definitions and the globals stay on the device.
#include <cstdio>

#include "snakehead/snakehead.hpp"
#include "snakehead_freertos.h"
#include "vm.hpp"

namespace {

bool read_serial(void*, std::uint8_t* buf, std::size_t n)
{
    return snakehead_board_read(reinterpret_cast<char*>(buf), n) == n;
}

void body()
{
    std::printf("snakehead vm: %u registers\n", static_cast<unsigned>(snakehead::vm::register_slots()));
    std::fflush(stdout);
    snakehead::vm::repl(read_serial, nullptr);
}

}  // namespace

int snakehead_program_main(int argc, char** argv)
{
    snakehead::run_host(body, argc, argv);
    return 0;
}
