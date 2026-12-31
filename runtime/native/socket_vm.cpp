// SPDX-License-Identifier: MIT
// socket's natives of the register VM, in a shvm built with --native socket (runtime/vm/build.py).
#include "vm_natives.hpp"

namespace {

namespace socket = snakehead::socket;
using snakehead::native::native;

const snakehead::vm::host::Entry entries[] = {
    {"socket:data", native<&socket::data>},
    {"socket:failure", native<&socket::failure>},
    {"socket:left", native<&socket::left>},
    {"socket:made", native<&socket::made>},
    {"socket:message", native<&socket::message>},
    {"socket:constant", native<&socket::constant>},
    {"socket:open", native<&socket::open>},
    {"socket:adopt", native<&socket::adopt>},
    {"socket:pair", native<&socket::pair>},
    {"socket:close", native<&socket::close>},
    {"socket:close_fd", native<&socket::close_fd>},
    {"socket:duplicate", native<&socket::duplicate>},
    {"socket:set_blocking", native<&socket::set_blocking>},
    {"socket:is_blocking", native<&socket::is_blocking>},
    {"socket:inheritable", native<&socket::inheritable>},
    {"socket:wait", native<&socket::wait>},
    {"socket:connect", native<&socket::connect>},
    {"socket:bind", native<&socket::bind>},
    {"socket:listen", native<&socket::listen>},
    {"socket:accept", native<&socket::accept>},
    {"socket:recv", native<&socket::recv>},
    {"socket:recvfrom", native<&socket::recvfrom>},
    {"socket:send", native<&socket::send>},
    {"socket:send_message", native<&socket::send_message>},
    {"socket:receive_message", native<&socket::receive_message>},
    {"socket:message_space", native<&socket::message_space>},
    {"socket:shutdown", native<&socket::shutdown>},
    {"socket:name", native<&socket::name>},
    {"socket:get_option", native<&socket::get_option>},
    {"socket:set_option", native<&socket::set_option>},
    {"socket:set_option_bytes", native<&socket::set_option_bytes>},
    {"socket:set_option_none", native<&socket::set_option_none>},
    {"socket:family_of", native<&socket::family_of>},
    {"socket:host_of", native<&socket::host_of>},
    {"socket:number_of", native<&socket::number_of>},
    {"socket:internet", native<&socket::internet>},
    {"socket:local", native<&socket::local>},
    {"socket:path_of", native<&socket::path_of>},
    {"socket:resolve", native<&socket::resolve>},
    {"socket:getaddrinfo", native<&socket::getaddrinfo>},
    {"socket:getnameinfo", native<&socket::getnameinfo>},
    {"socket:host_entry", native<&socket::host_entry>},
    {"socket:hostname", native<&socket::hostname>},
    {"socket:service_port", native<&socket::service_port>},
    {"socket:service_name", native<&socket::service_name>},
    {"socket:protocol_number", native<&socket::protocol_number>},
    {"socket:pton", native<&socket::pton>},
    {"socket:ntop", native<&socket::ntop>},
    {"socket:aton", native<&socket::aton>},
    {"socket:interfaces", native<&socket::interfaces>},
    {"socket:interface_number", native<&socket::interface_number>},
    {"socket:interface_name", native<&socket::interface_name>},
    {nullptr, nullptr},
};
snakehead::vm::host::Natives added(entries);

}  // namespace
