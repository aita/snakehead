// SPDX-License-Identifier: MIT
// lzma's natives of the register VM, in a shvm built with --native lzma (runtime/vm/build.py).
#include "vm_natives.hpp"

namespace {

namespace lzma = snakehead::lzma;
using snakehead::native::native;

const snakehead::vm::host::Entry entries[] = {
    {"lzma:failure", native<&lzma::failure>},
    {"lzma:ended", native<&lzma::ended>},
    {"lzma:left", native<&lzma::left>},
    {"lzma:made", native<&lzma::made>},
    {"lzma:message", native<&lzma::message>},
    {"lzma:data", native<&lzma::data>},
    {"lzma:open_compress", native<&lzma::open_compress>},
    {"lzma:open_decompress", native<&lzma::open_decompress>},
    {"lzma:compress", native<&lzma::compress>},
    {"lzma:decompress", native<&lzma::decompress>},
    {"lzma:check", native<&lzma::check>},
    {"lzma:is_check_supported", native<&lzma::is_check_supported>},
    {nullptr, nullptr},
};
snakehead::vm::host::Natives added(entries);

}  // namespace
