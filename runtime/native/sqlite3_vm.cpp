// SPDX-License-Identifier: MIT
// sqlite3's natives of the register VM, in a shvm built with --native sqlite3 (runtime/vm/build.py).
#include "vm_natives.hpp"

namespace {

namespace sqlite3 = snakehead::sqlite3;
using snakehead::native::native;

const snakehead::vm::host::Entry entries[] = {
    {"sqlite3:failure", native<&sqlite3::failure>},
    {"sqlite3:left", native<&sqlite3::left>},
    {"sqlite3:made", native<&sqlite3::made>},
    {"sqlite3:message", native<&sqlite3::message>},
    {"sqlite3:open", native<&sqlite3::open>},
    {"sqlite3:close", native<&sqlite3::close>},
    {"sqlite3:exec", native<&sqlite3::exec>},
    {"sqlite3:script", native<&sqlite3::script>},
    {"sqlite3:prepare", native<&sqlite3::prepare>},
    {"sqlite3:step", native<&sqlite3::step>},
    {"sqlite3:reset", native<&sqlite3::reset>},
    {"sqlite3:bind", native<&sqlite3::bind>},
    {"sqlite3:next", native<&sqlite3::next>},
    {"sqlite3:status", native<&sqlite3::status>},
    {"sqlite3:data", native<&sqlite3::data>},
    {"sqlite3:error", native<&sqlite3::error>},
    {"sqlite3:undecodable", native<&sqlite3::undecodable>},
    {"sqlite3:column_count", native<&sqlite3::column_count>},
    {"sqlite3:parameter_count", native<&sqlite3::parameter_count>},
    {"sqlite3:column_name", native<&sqlite3::column_name>},
    {"sqlite3:parameter_name", native<&sqlite3::parameter_name>},
    {"sqlite3:figure", native<&sqlite3::figure>},
    {"sqlite3:limit", native<&sqlite3::limit>},
    {"sqlite3:hold", native<&sqlite3::hold>},
    {"sqlite3:let_go", native<&sqlite3::let_go>},
    {"sqlite3:define", native<&sqlite3::define>},
    {"sqlite3:calling", native<&sqlite3::calling>},
    {"sqlite3:call_values", native<&sqlite3::call_values>},
    {"sqlite3:call_result", native<&sqlite3::call_result>},
    {"sqlite3:call_failed", native<&sqlite3::call_failed>},
    {"sqlite3:tidy", native<&sqlite3::tidy>},
    {"sqlite3:interrupt", native<&sqlite3::interrupt>},
    {"sqlite3:version", native<&sqlite3::version>},
    {"sqlite3:complete", native<&sqlite3::complete>},
    {"sqlite3:this_thread", native<&sqlite3::this_thread>},
    {nullptr, nullptr},
};
snakehead::vm::host::Natives added(entries);

}  // namespace
