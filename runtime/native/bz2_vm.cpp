// SPDX-License-Identifier: MIT
// bz2's natives of the register VM, in a shvm built with --native bz2 (runtime/vm/build.py).
#include "vm_natives.hpp"

namespace {

namespace bz2 = snakehead::bz2;
using snakehead::native::native;

const snakehead::vm::host::Entry entries[] = {
    {"bz2:failure", native<&bz2::failure>},
    {"bz2:ended", native<&bz2::ended>},
    {"bz2:left", native<&bz2::left>},
    {"bz2:made", native<&bz2::made>},
    {"bz2:message", native<&bz2::message>},
    {"bz2:data", native<&bz2::data>},
    {"bz2:open_compress", native<&bz2::open_compress>},
    {"bz2:open_decompress", native<&bz2::open_decompress>},
    {"bz2:compress", native<&bz2::compress>},
    {"bz2:decompress", native<&bz2::decompress>},
    {nullptr, nullptr},
};
snakehead::vm::host::Natives added(entries);

}  // namespace
