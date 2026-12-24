// SPDX-License-Identifier: MIT
// hashlib's natives of the register VM, in a shvm built with --native hashlib (runtime/vm/build.py).
#include "vm_natives.hpp"

namespace {

namespace hashlib = snakehead::hashlib;
using snakehead::native::native;

const snakehead::vm::host::Entry entries[] = {
    {"hashlib:open", native<&hashlib::open>},
    {"hashlib:open_blake2", native<&hashlib::open_blake2>},
    {"hashlib:update", native<&hashlib::update>},
    {"hashlib:digest", native<&hashlib::digest>},
    {"hashlib:copy", native<&hashlib::copy>},
    {"hashlib:pbkdf2", native<&hashlib::pbkdf2>},
    {"hashlib:padded", native<&hashlib::padded>},
    {"hashlib:same", native<&hashlib::same>},
    {nullptr, nullptr},
};
snakehead::vm::host::Natives added(entries);

}  // namespace
