// SPDX-License-Identifier: MIT
// ssl's natives of the register VM, in a shvm built with --native ssl (runtime/vm/build.py).
#include "vm_natives.hpp"

namespace {

namespace ssl = snakehead::ssl;
using snakehead::native::native;

const snakehead::vm::host::Entry entries[] = {
    {"ssl:data", native<&ssl::data>},
    {"ssl:failure", native<&ssl::failure>},
    {"ssl:left", native<&ssl::left>},
    {"ssl:made", native<&ssl::made>},
    {"ssl:message", native<&ssl::message>},
    {"ssl:new_context", native<&ssl::new_context>},
    {"ssl:setting", native<&ssl::setting>},
    {"ssl:set", native<&ssl::set>},
    {"ssl:set_ciphers", native<&ssl::set_ciphers>},
    {"ssl:get_ciphers", native<&ssl::get_ciphers>},
    {"ssl:load_cert_chain", native<&ssl::load_cert_chain>},
    {"ssl:load_verify_locations", native<&ssl::load_verify_locations>},
    {"ssl:add_certificates", native<&ssl::add_certificates>},
    {"ssl:set_default_verify_paths", native<&ssl::set_default_verify_paths>},
    {"ssl:default_verify_paths", native<&ssl::default_verify_paths>},
    {"ssl:store", native<&ssl::store>},
    {"ssl:set_alpn", native<&ssl::set_alpn>},
    {"ssl:set_curve", native<&ssl::set_curve>},
    {"ssl:set_keylog", native<&ssl::set_keylog>},
    {"ssl:wrap", native<&ssl::wrap>},
    {"ssl:handshake", native<&ssl::handshake>},
    {"ssl:read", native<&ssl::read>},
    {"ssl:write", native<&ssl::write>},
    {"ssl:shut", native<&ssl::shut>},
    {"ssl:pending", native<&ssl::pending>},
    {"ssl:about", native<&ssl::about>},
    {"ssl:peer", native<&ssl::peer>},
    {"ssl:chain", native<&ssl::chain>},
    {"ssl:binding", native<&ssl::binding>},
    {"ssl:ask_certificate", native<&ssl::ask_certificate>},
    {"ssl:session", native<&ssl::session>},
    {"ssl:use_session", native<&ssl::use_session>},
    {"ssl:session_reused", native<&ssl::session_reused>},
    {"ssl:session_about", native<&ssl::session_about>},
    {"ssl:version", native<&ssl::version>},
    {"ssl:version_number", native<&ssl::version_number>},
    {"ssl:random", native<&ssl::random>},
    {"ssl:random_ready", native<&ssl::random_ready>},
    {"ssl:add_random", native<&ssl::add_random>},
    {"ssl:decode_file", native<&ssl::decode_file>},
    {"ssl:system_certificates", native<&ssl::system_certificates>},
    {nullptr, nullptr},
};
snakehead::vm::host::Natives added(entries);

}  // namespace
