// SPDX-License-Identifier: MIT
// zlib's natives of the register VM, in a shvm built with --native zlib (runtime/vm/build.py).
#include "vm_natives.hpp"

namespace {

namespace zlib = snakehead::zlib;
using snakehead::native::native;

const snakehead::vm::host::Entry entries[] = {
    {"zlib:data", native<&zlib::data>},
    {"zlib:ended", native<&zlib::ended>},
    {"zlib:failure", native<&zlib::failure>},
    {"zlib:left", native<&zlib::left>},
    {"zlib:made", native<&zlib::made>},
    {"zlib:message", native<&zlib::message>},
    {"zlib:compress", native<&zlib::compress>},
    {"zlib:decompress", native<&zlib::decompress>},
    {"zlib:open_deflate", native<&zlib::open_deflate>},
    {"zlib:open_inflate", native<&zlib::open_inflate>},
    {"zlib:deflate", native<&zlib::deflate>},
    {"zlib:inflate", native<&zlib::inflate>},
    {"zlib:copy", native<&zlib::copy>},
    {"zlib:crc32", native<&zlib::crc32>},
    {"zlib:adler32", native<&zlib::adler32>},
    {"zlib:version", native<&zlib::version>},
    {nullptr, nullptr},
};
snakehead::vm::host::Natives added(entries);

}  // namespace
