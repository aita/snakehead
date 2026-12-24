// SPDX-License-Identifier: MIT
// compression.zstd's natives of the register VM, in a shvm built with --native zstd (runtime/vm/build.py).
#include "vm_natives.hpp"

namespace {

namespace zstd = snakehead::zstd;
using snakehead::native::native;

const snakehead::vm::host::Entry entries[] = {
    {"zstd:failure", native<&zstd::failure>},
    {"zstd:ended", native<&zstd::ended>},
    {"zstd:left", native<&zstd::left>},
    {"zstd:made", native<&zstd::made>},
    {"zstd:message", native<&zstd::message>},
    {"zstd:data", native<&zstd::data>},
    {"zstd:version", native<&zstd::version>},
    {"zstd:version_number", native<&zstd::version_number>},
    {"zstd:default_level", native<&zstd::default_level>},
    {"zstd:bound", native<&zstd::bound>},
    {"zstd:open_dict", native<&zstd::open_dict>},
    {"zstd:open", native<&zstd::open>},
    {"zstd:set_parameter", native<&zstd::set_parameter>},
    {"zstd:load_dict", native<&zstd::load_dict>},
    {"zstd:pledge", native<&zstd::pledge>},
    {"zstd:compress", native<&zstd::compress>},
    {"zstd:decompress", native<&zstd::decompress>},
    {"zstd:train", native<&zstd::train>},
    {"zstd:finalize", native<&zstd::finalize>},
    {"zstd:frame_size", native<&zstd::frame_size>},
    {"zstd:frame_info", native<&zstd::frame_info>},
    {nullptr, nullptr},
};
snakehead::vm::host::Natives added(entries);

}  // namespace
