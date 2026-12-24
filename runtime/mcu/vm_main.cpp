// SPDX-License-Identifier: MIT
// The register VM as a board's program (runtime/mcu/build.py --vm): the REPL's device side
// over the board's serial line. `snakehead repl --device CMD` talks to it: each chunk comes as
// "SHRP", its length and its image; the VM runs it and answers with its output, then "\x1e" and
// the status (runtime/vm/vm.hpp). The definitions and the globals stay on the device.
//
// With SNAKEHEAD_VM_PROGRAM (runtime/mcu/build.py --vm PROGRAM), it runs a program instead: its
// image, which the build links in as a constant (in flash), loaded where it is or copied into
// RAM as the VM's --image option says.
#include <cstdio>

#include "snakehead/snakehead.hpp"
#include "snakehead_freertos.h"
#include "vm.hpp"

#if defined(SNAKEHEAD_VM_PROGRAM)
extern "C" const std::uint8_t snakehead_vm_image[];
extern "C" const std::uint32_t snakehead_vm_image_size;
#endif

namespace {

#if defined(SNAKEHEAD_VM_PROGRAM)
int status = 0;
#endif

bool read_serial(void*, std::uint8_t* buf, std::size_t n)
{
    return snakehead_board_read(reinterpret_cast<char*>(buf), n) == n;
}

void body()
{
#if defined(SNAKEHEAD_VM_PROGRAM)
    snakehead::vm::Image* im = nullptr;
    if (const char* err = snakehead::vm::load(snakehead_vm_image, snakehead_vm_image_size, &im)) {
        snakehead::write_line(snakehead::Stream::err, std::string("vm: ") + err);
        status = 3;
        return;
    }
    status = snakehead::vm::run(im);
    return;
#endif
    snakehead::write_line(snakehead::Stream::out, "snakehead vm: " + std::to_string(snakehead::vm::register_slots()) + " registers");
    snakehead::vm::repl(read_serial, nullptr);
}

}  // namespace

int snakehead_program_main(int argc, char** argv)
{
    snakehead::run_host(body, argc, argv);
#if defined(SNAKEHEAD_VM_PROGRAM)
    return status;
#else
    return 0;
#endif
}
