# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
# mypy: disable-error-code="empty-body"
"""This module provides socket operations and some related functions.
On Unix, it supports IP (Internet Protocol) and Unix domain sockets.
On other systems, it only supports IP. Functions specific for a
socket are available as methods of the socket object.

Functions:

socket() -- create a new socket object
socketpair() -- create a pair of new socket objects [*]
fromfd() -- create a socket object from an open file descriptor [*]
send_fds() -- Send file descriptor to the socket.
recv_fds() -- Receive file descriptors from the socket.
gethostname() -- return the current hostname
gethostbyname() -- map a hostname to its IP number
gethostbyaddr() -- map an IP number or hostname to DNS info
getservbyname() -- map a service name and a protocol name to a port number
getprotobyname() -- map a protocol name (e.g. 'tcp') to a number
ntohs(), ntohl() -- convert 16, 32 bit int from network to host byte order
htons(), htonl() -- convert 16, 32 bit int from host to network byte order
inet_aton() -- convert IP addr string (123.45.67.89) to 32-bit packed format
inet_ntoa() -- convert 32-bit packed format IP to string (123.45.67.89)
socket.getdefaulttimeout() -- get the default timeout value
socket.setdefaulttimeout() -- set the default timeout value
create_connection() -- connects to an address, with an optional timeout and
                       optional source address.
create_server() -- create a TCP socket and bind it to a specified address.

 [*] not available on all platforms!

Snakehead: the system's own sockets, of the families AF_INET, AF_INET6 and AF_UNIX, called by the binding
runtime/native/socket.cpp, which is only in a program that imports this module (docs/design/socket.md). A thread
that waits in a call holds up neither the other threads nor a collection. A socket or a makefile() that the program
lets go of without close() is closed when the collector finds it, so the other side sees the end only then: use
`with`, or close(). An address is an Any, as typeshed has it. The constants AI_*, MSG_* and the others are plain
ints, but those of AddressFamily and SocketKind; one that the system does not have is -1. A host name is ASCII.

The classes, the checks and the messages are those of CPython 3.14's Lib/socket.py and Modules/socketmodule.c.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: one class
over functions of the runtime's that make one call each; SocketIO below FileIO, whose buffers io's classes use.
"""

import io
import sys
from typing import Any, Final, Self

from snakehead_sockets import (AF_INET, AF_INET6, AF_UNIX, AF_UNSPEC, SOCK_CLOEXEC, SOCK_DGRAM, SOCK_NONBLOCK, SOCK_RAW, SOCK_RDM,
                           SOCK_SEQPACKET, SOCK_STREAM, TIMED_OUT, AddressFamily, Endpoint, SocketIO, SocketKind,
                               again, deadline, family_of, kind_of)
from snakehead import cpp
from snakehead_files import EINTR, os_error

__all__ = ["AF_INET", "AF_INET6", "AF_UNIX", "AF_UNSPEC", "AI_ADDRCONFIG", "AI_ALL", "AI_CANONNAME",
           "AI_NUMERICHOST", "AI_NUMERICSERV", "AI_PASSIVE", "AI_V4MAPPED", "AddressFamily", "CMSG_LEN",
           "CMSG_SPACE", "EAGAIN", "EAI_ADDRFAMILY", "EAI_AGAIN", "EAI_BADFLAGS", "EAI_FAIL", "EAI_FAMILY",
           "EAI_MEMORY", "EAI_NODATA", "EAI_NONAME", "EAI_OVERFLOW", "EAI_SERVICE", "EAI_SOCKTYPE", "EAI_SYSTEM",
           "EBADF", "EWOULDBLOCK", "INADDR_ALLHOSTS_GROUP", "INADDR_ANY", "INADDR_BROADCAST", "INADDR_LOOPBACK",
           "INADDR_MAX_LOCAL_GROUP", "INADDR_NONE", "INADDR_UNSPEC_GROUP", "IPPORT_RESERVED",
           "IPPORT_USERRESERVED", "IPPROTO_AH", "IPPROTO_DSTOPTS", "IPPROTO_EGP", "IPPROTO_ESP",
           "IPPROTO_FRAGMENT", "IPPROTO_GRE", "IPPROTO_HOPOPTS", "IPPROTO_ICMP", "IPPROTO_ICMPV6", "IPPROTO_IDP",
           "IPPROTO_IGMP", "IPPROTO_IP", "IPPROTO_IPIP", "IPPROTO_IPV6", "IPPROTO_NONE", "IPPROTO_PIM",
           "IPPROTO_PUP", "IPPROTO_RAW", "IPPROTO_ROUTING", "IPPROTO_RSVP", "IPPROTO_SCTP", "IPPROTO_TCP",
           "IPPROTO_TP", "IPPROTO_UDP", "IPPROTO_UDPLITE", "IPV6_CHECKSUM", "IPV6_DONTFRAG", "IPV6_DSTOPTS",
           "IPV6_HOPLIMIT", "IPV6_HOPOPTS", "IPV6_JOIN_GROUP", "IPV6_LEAVE_GROUP", "IPV6_MULTICAST_HOPS",
           "IPV6_MULTICAST_IF", "IPV6_MULTICAST_LOOP", "IPV6_NEXTHOP", "IPV6_PATHMTU", "IPV6_PKTINFO",
           "IPV6_RECVDSTOPTS", "IPV6_RECVERR", "IPV6_RECVHOPLIMIT", "IPV6_RECVHOPOPTS", "IPV6_RECVPATHMTU",
           "IPV6_RECVPKTINFO", "IPV6_RECVRTHDR", "IPV6_RECVTCLASS", "IPV6_RTHDR", "IPV6_RTHDRDSTOPTS",
           "IPV6_RTHDR_TYPE_0", "IPV6_TCLASS", "IPV6_UNICAST_HOPS", "IPV6_V6ONLY", "IP_ADD_MEMBERSHIP",
           "IP_ADD_SOURCE_MEMBERSHIP", "IP_BIND_ADDRESS_NO_PORT", "IP_BLOCK_SOURCE", "IP_DEFAULT_MULTICAST_LOOP",
           "IP_DEFAULT_MULTICAST_TTL", "IP_DROP_MEMBERSHIP", "IP_DROP_SOURCE_MEMBERSHIP", "IP_FREEBIND",
           "IP_HDRINCL", "IP_MAX_MEMBERSHIPS", "IP_MULTICAST_IF", "IP_MULTICAST_LOOP", "IP_MULTICAST_TTL",
           "IP_OPTIONS", "IP_PKTINFO", "IP_RECVERR", "IP_RECVOPTS", "IP_RECVORIGDSTADDR", "IP_RECVRETOPTS",
           "IP_RECVTOS", "IP_RECVTTL", "IP_RETOPTS", "IP_TOS", "IP_TRANSPARENT", "IP_TTL", "IP_UNBLOCK_SOURCE",
           "MSG_CMSG_CLOEXEC", "MSG_CONFIRM", "MSG_CTRUNC", "MSG_DONTROUTE", "MSG_DONTWAIT", "MSG_EOR",
           "MSG_ERRQUEUE", "MSG_FASTOPEN", "MSG_MORE", "MSG_NOSIGNAL", "MSG_OOB", "MSG_PEEK", "MSG_TRUNC",
           "MSG_WAITALL", "NI_DGRAM", "NI_IDN", "NI_MAXHOST", "NI_MAXSERV", "NI_NAMEREQD", "NI_NOFQDN",
           "NI_NUMERICHOST", "NI_NUMERICSERV", "SCM_CREDENTIALS", "SCM_RIGHTS", "SHUT_RD", "SHUT_RDWR", "SHUT_WR",
           "SOCK_CLOEXEC", "SOCK_DGRAM", "SOCK_NONBLOCK", "SOCK_RAW", "SOCK_RDM", "SOCK_SEQPACKET", "SOCK_STREAM",
           "SOL_IP", "SOL_SOCKET", "SOL_TCP", "SOL_UDP", "SOMAXCONN", "SO_ACCEPTCONN", "SO_BINDTODEVICE",
           "SO_BINDTOIFINDEX", "SO_BROADCAST", "SO_DEBUG", "SO_DOMAIN", "SO_DONTROUTE", "SO_ERROR",
           "SO_INCOMING_CPU", "SO_KEEPALIVE", "SO_LINGER", "SO_MARK", "SO_OOBINLINE", "SO_ORIGINAL_DST",
           "SO_PASSCRED", "SO_PASSSEC", "SO_PEERCRED", "SO_PEERSEC", "SO_PRIORITY", "SO_PROTOCOL", "SO_RCVBUF",
           "SO_RCVLOWAT", "SO_RCVTIMEO", "SO_REUSEADDR", "SO_REUSEPORT", "SO_SNDBUF", "SO_SNDLOWAT",
           "SO_SNDTIMEO", "SO_TYPE", "SocketIO", "SocketKind", "SocketType", "TCP_CONGESTION", "TCP_CORK",
           "TCP_DEFER_ACCEPT", "TCP_FASTOPEN", "TCP_INFO", "TCP_KEEPCNT", "TCP_KEEPIDLE", "TCP_KEEPINTVL",
           "TCP_LINGER2", "TCP_MAXSEG", "TCP_MD5SIG", "TCP_NODELAY", "TCP_QUEUE_SEQ", "TCP_QUICKACK",
           "TCP_REPAIR", "TCP_REPAIR_OPTIONS", "TCP_REPAIR_QUEUE", "TCP_SYNCNT", "TCP_THIN_DUPACK",
           "TCP_THIN_LINEAR_TIMEOUTS", "TCP_TIMESTAMP", "TCP_USER_TIMEOUT", "TCP_WINDOW_CLAMP", "close",
           "create_connection", "create_server", "dup", "fromfd", "gaierror", "getaddrinfo", "getdefaulttimeout",
           "getfqdn", "gethostbyaddr", "gethostbyname", "gethostbyname_ex", "gethostname", "getnameinfo",
           "getprotobyname", "getservbyname", "getservbyport", "has_dualstack_ipv6", "has_ipv6", "herror",
           "htonl", "htons", "if_indextoname", "if_nameindex", "if_nametoindex", "inet_aton", "inet_ntoa",
           "inet_ntop", "inet_pton", "ntohl", "ntohs", "recv_fds", "send_fds", "setdefaulttimeout", "socket",
           "socketpair", "error", "timeout", "_snk_on_this_system", "_GLOBAL_DEFAULT_TIMEOUT"]


# The runtime's (runtime/include/snakehead/native.hpp): an int below zero is an error, TIMED_OUT or os_error()'s.


@cpp("snakehead::socket::failure", allocates=None)
def _failure(reply: Any) -> int: ...


@cpp("snakehead::socket::message", allocates=None)
def _message(reply: Any) -> str: ...


@cpp("snakehead::socket::data", allocates=None)
def _data(reply: Any) -> bytes: ...


@cpp("snakehead::socket::left", allocates=None)
def _left(reply: Any) -> int: ...


@cpp("snakehead::socket::made", allocates=None)
def _made(reply: Any) -> Any: ...


@cpp("snakehead::socket::constant", raises=False, allocates=None)
def _constant(name: str) -> int: ...


@cpp("snakehead::socket::open", raises=False, allocates="allocates a reply")
def _open(family: int, type: int, proto: int) -> Any: ...


@cpp("snakehead::socket::adopt", raises=False, allocates="allocates a reply")
def _adopt(fd: int) -> Any: ...


@cpp("snakehead::socket::pair", raises=False, allocates="allocates a reply")
def _pair(family: int, type: int, proto: int) -> Any: ...


@cpp("snakehead::socket::close", waits=True, allocates=None)
def _close(s: Any, keep: bool) -> int: ...


@cpp("snakehead::socket::close_fd", raises=False, waits=True, allocates=None)
def _close_fd(fd: int) -> int: ...


@cpp("snakehead::socket::duplicate", raises=False, allocates=None)
def _duplicate(fd: int) -> int: ...


@cpp("snakehead::socket::set_blocking", raises=False, allocates=None)
def _set_blocking(fd: int, on: bool) -> int: ...


@cpp("snakehead::socket::is_blocking", raises=False, allocates=None)
def _is_blocking(fd: int) -> bool: ...


@cpp("snakehead::socket::inheritable", raises=False, allocates=None)
def _inheritable(fd: int, on: int) -> int: ...


@cpp("snakehead::socket::wait", raises=False, waits=True, allocates=None)
def _wait(fd: int, writing: bool, timeout: float) -> int: ...


@cpp("snakehead::socket::connect", raises=False, waits=True, allocates=None)
def _connect(fd: int, address: bytes, timeout: float, again: bool) -> int: ...


@cpp("snakehead::socket::bind", raises=False, allocates=None)
def _bind(fd: int, address: bytes) -> int: ...


@cpp("snakehead::socket::listen", raises=False, allocates=None)
def _listen(fd: int, backlog: int) -> int: ...


@cpp("snakehead::socket::accept", raises=False, waits=True, allocates="allocates a reply")
def _accept(fd: int, timeout: float) -> Any: ...


@cpp("snakehead::socket::recvfrom", raises=False, waits=True, allocates="allocates a reply")
def _recvfrom(fd: int, size: int, flags: int, timeout: float) -> Any: ...


@cpp("snakehead::socket::send_message", raises=False, waits=True, allocates=None)
def _send_message(fd: int, data: bytes, ancillary: bytes, flags: int, address: bytes, timeout: float) -> int: ...


@cpp("snakehead::socket::receive_message", raises=False, waits=True, allocates="allocates a reply")
def _receive_message(fd: int, size: int, ancillary: int, flags: int, timeout: float) -> Any: ...


@cpp("snakehead::socket::message_space", raises=False, allocates=None)
def _message_space(size: int, padded: bool) -> int: ...


@cpp("snakehead::socket::shutdown", raises=False, allocates=None)
def _shutdown(fd: int, how: int) -> int: ...


@cpp("snakehead::socket::name", raises=False, allocates="allocates a reply")
def _name(fd: int, peer: bool) -> Any: ...


@cpp("snakehead::socket::get_option", raises=False, allocates="allocates a reply")
def _get_option(fd: int, level: int, option: int, size: int) -> Any: ...


@cpp("snakehead::socket::set_option", raises=False, allocates=None)
def _set_option(fd: int, level: int, option: int, value: int) -> int: ...


@cpp("snakehead::socket::set_option_bytes", raises=False, allocates=None)
def _set_option_bytes(fd: int, level: int, option: int, value: bytes) -> int: ...


@cpp("snakehead::socket::set_option_none", raises=False, allocates=None)
def _set_option_none(fd: int, level: int, option: int, size: int) -> int: ...


@cpp("snakehead::socket::family_of", raises=False, allocates=None)
def _family_of(address: bytes) -> int: ...


@cpp("snakehead::socket::host_of", raises=False, allocates="allocates a str")
def _host_of(address: bytes) -> str: ...


@cpp("snakehead::socket::number_of", raises=False, allocates=None)
def _number_of(address: bytes, which: int) -> int: ...


@cpp("snakehead::socket::internet", raises=False, allocates="allocates bytes")
def _internet(address: bytes, port: int, flow: int, scope: int) -> bytes: ...


@cpp("snakehead::socket::local", raises=False, allocates="allocates bytes")
def _local(path: bytes) -> bytes: ...


@cpp("snakehead::socket::path_of", raises=False, allocates="allocates bytes")
def _path_of(address: bytes) -> bytes: ...


@cpp("snakehead::socket::resolve", raises=False, waits=True, allocates="allocates a reply")
def _resolve(host: bytes, family: int) -> Any: ...


@cpp("snakehead::socket::getaddrinfo", raises=False, waits=True, allocates="allocates a reply")
def _getaddrinfo(host: bytes, any_host: bool, port: bytes, any_port: bool, family: int, type: int, proto: int, flags: int) -> Any: ...


@cpp("snakehead::socket::getnameinfo", raises=False, waits=True, allocates="allocates a reply")
def _getnameinfo(address: bytes, flags: int) -> Any: ...


@cpp("snakehead::socket::host_entry", raises=False, waits=True, allocates="allocates a reply")
def _host_entry(address: bytes, given: bytes, by_address: bool) -> Any: ...


@cpp("snakehead::socket::hostname", raises=False, allocates="allocates a reply")
def _hostname() -> Any: ...


@cpp("snakehead::socket::service_port", raises=False, waits=True, allocates=None)
def _service_port(name: bytes, protocol: bytes) -> int: ...


@cpp("snakehead::socket::service_name", raises=False, waits=True, allocates="allocates bytes")
def _service_name(port: int, protocol: bytes) -> bytes: ...


@cpp("snakehead::socket::protocol_number", raises=False, waits=True, allocates=None)
def _protocol_number(name: bytes) -> int: ...


@cpp("snakehead::socket::pton", raises=False, allocates="allocates a reply")
def _pton(family: int, text: bytes) -> Any: ...


@cpp("snakehead::socket::ntop", raises=False, allocates="allocates a str")
def _ntop(family: int, packed: bytes) -> str: ...


@cpp("snakehead::socket::aton", raises=False, allocates="allocates bytes")
def _aton(text: bytes) -> bytes: ...


@cpp("snakehead::socket::interfaces", raises=False, allocates="allocates a reply")
def _interfaces() -> Any: ...


@cpp("snakehead::socket::interface_number", raises=False, allocates=None)
def _interface_number(name: bytes) -> int: ...


@cpp("snakehead::socket::interface_name", raises=False, allocates="allocates a reply")
def _interface_name(number: int) -> Any: ...


@cpp("snakehead::socket::new_context", raises=False, allocates="allocates a reply")
def _new_context(protocol: int) -> Any: ...


@cpp("snakehead::socket::setting", raises=False, allocates=None)
def _setting(context: Any, which: int) -> int: ...


@cpp("snakehead::socket::set", raises=False, allocates=None)
def _set(context: Any, which: int, value: int) -> bool: ...


@cpp("snakehead::socket::set_ciphers", raises=False, allocates="allocates a reply")
def _set_ciphers(context: Any, list: bytes) -> Any: ...


@cpp("snakehead::socket::get_ciphers", raises=False, allocates="allocates a reply")
def _get_ciphers(context: Any) -> Any: ...


@cpp("snakehead::socket::load_cert_chain", raises=False, allocates="allocates a reply")
def _load_cert_chain(context: Any, certificate: bytes, key: bytes, password: bytes, has_password: bool) -> Any: ...


@cpp("snakehead::socket::load_verify_locations", raises=False, allocates="allocates a reply")
def _load_verify_locations(context: Any, file: bytes, directory: bytes) -> Any: ...


@cpp("snakehead::socket::add_certificates", raises=False, allocates="allocates a reply")
def _add_certificates(context: Any, data: bytes, pem: bool) -> Any: ...


@cpp("snakehead::socket::set_default_verify_paths", raises=False, allocates="allocates a reply")
def _set_default_verify_paths(context: Any) -> Any: ...


@cpp("snakehead::socket::default_verify_paths", raises=False, allocates="allocates a reply")
def _default_verify_paths() -> Any: ...


@cpp("snakehead::socket::store", raises=False, allocates="allocates a reply")
def _store(context: Any, words: bool, numbers: bool) -> Any: ...


@cpp("snakehead::socket::set_alpn", raises=False, allocates=None)
def _set_alpn(context: Any, protocols: bytes) -> bool: ...


@cpp("snakehead::socket::set_curve", raises=False, allocates="allocates a reply")
def _set_curve(context: Any, name: bytes) -> Any: ...


@cpp("snakehead::socket::set_keylog", raises=False, allocates="allocates a reply")
def _set_keylog(context: Any, name: bytes) -> Any: ...


@cpp("snakehead::socket::wrap", raises=False, allocates="allocates a reply")
def _wrap(context: Any, fd: int, server: bool, hostname: bytes, check: bool, later: bool) -> Any: ...


@cpp("snakehead::socket::handshake", raises=False, allocates="allocates a reply")
def _handshake(connection: Any, timeout: float) -> Any: ...


@cpp("snakehead::socket::read", raises=False, allocates="allocates a reply")
def _read(connection: Any, size: int, timeout: float) -> Any: ...


@cpp("snakehead::socket::write", raises=False, allocates="allocates a reply")
def _write(connection: Any, data: bytes, at: int, timeout: float) -> Any: ...


@cpp("snakehead::socket::shut", raises=False, allocates="allocates a reply")
def _shut(connection: Any, timeout: float) -> Any: ...


@cpp("snakehead::socket::pending", raises=False, allocates=None)
def _pending(connection: Any) -> int: ...


@cpp("snakehead::socket::about", raises=False, allocates="allocates a reply")
def _about(connection: Any, which: int) -> Any: ...


@cpp("snakehead::socket::peer", raises=False, allocates="allocates a reply")
def _peer(connection: Any, words: bool) -> Any: ...


@cpp("snakehead::socket::chain", raises=False, allocates="allocates a reply")
def _chain(connection: Any, verified: bool) -> Any: ...


@cpp("snakehead::socket::binding", raises=False, allocates="allocates a reply")
def _binding(connection: Any) -> Any: ...


@cpp("snakehead::socket::ask_certificate", raises=False, allocates="allocates a reply")
def _ask_certificate(connection: Any) -> Any: ...


@cpp("snakehead::socket::session", raises=False, allocates="allocates a reply")
def _session(connection: Any) -> Any: ...


@cpp("snakehead::socket::use_session", raises=False, allocates="allocates a reply")
def _use_session(connection: Any, of: Any) -> Any: ...


@cpp("snakehead::socket::session_reused", raises=False, allocates=None)
def _session_reused(connection: Any) -> bool: ...


@cpp("snakehead::socket::session_about", raises=False, allocates="allocates a reply")
def _session_about(of: Any) -> Any: ...


@cpp("snakehead::socket::version", raises=False, allocates="allocates a str")
def _version() -> str: ...


@cpp("snakehead::socket::version_number", raises=False, allocates=None)
def _version_number() -> int: ...


@cpp("snakehead::socket::random", raises=False, allocates="allocates a reply")
def _random(size: int) -> Any: ...


@cpp("snakehead::socket::random_ready", raises=False, allocates=None)
def _random_ready() -> bool: ...


@cpp("snakehead::socket::decode_file", raises=False, allocates="allocates a reply")
def _decode_file(name: bytes) -> Any: ...


@cpp("snakehead::socket::system_certificates", raises=False, allocates="allocates a reply")
def _system_certificates(name: bytes) -> Any: ...


def _snk_on_this_system() -> None:
    """What an import of the module runs (Syntax.Implicit_import.some_systems)."""
    if sys.platform == "emscripten":
        raise ImportError("socket is not supported on WebAssembly yet")


AI_ADDRCONFIG: int = _constant("AI_ADDRCONFIG")
AI_ALL: int = _constant("AI_ALL")
AI_CANONNAME: int = _constant("AI_CANONNAME")
AI_NUMERICHOST: int = _constant("AI_NUMERICHOST")
AI_NUMERICSERV: int = _constant("AI_NUMERICSERV")
AI_PASSIVE: int = _constant("AI_PASSIVE")
AI_V4MAPPED: int = _constant("AI_V4MAPPED")
EAI_ADDRFAMILY: int = _constant("EAI_ADDRFAMILY")
EAI_AGAIN: int = _constant("EAI_AGAIN")
EAI_BADFLAGS: int = _constant("EAI_BADFLAGS")
EAI_FAIL: int = _constant("EAI_FAIL")
EAI_FAMILY: int = _constant("EAI_FAMILY")
EAI_MEMORY: int = _constant("EAI_MEMORY")
EAI_NODATA: int = _constant("EAI_NODATA")
EAI_NONAME: int = _constant("EAI_NONAME")
EAI_OVERFLOW: int = _constant("EAI_OVERFLOW")
EAI_SERVICE: int = _constant("EAI_SERVICE")
EAI_SOCKTYPE: int = _constant("EAI_SOCKTYPE")
EAI_SYSTEM: int = _constant("EAI_SYSTEM")
IPPROTO_AH: int = _constant("IPPROTO_AH")
IPPROTO_DSTOPTS: int = _constant("IPPROTO_DSTOPTS")
IPPROTO_EGP: int = _constant("IPPROTO_EGP")
IPPROTO_ESP: int = _constant("IPPROTO_ESP")
IPPROTO_FRAGMENT: int = _constant("IPPROTO_FRAGMENT")
IPPROTO_GRE: int = _constant("IPPROTO_GRE")
IPPROTO_HOPOPTS: int = _constant("IPPROTO_HOPOPTS")
IPPROTO_ICMP: int = _constant("IPPROTO_ICMP")
IPPROTO_ICMPV6: int = _constant("IPPROTO_ICMPV6")
IPPROTO_IDP: int = _constant("IPPROTO_IDP")
IPPROTO_IGMP: int = _constant("IPPROTO_IGMP")
IPPROTO_IP: int = _constant("IPPROTO_IP")
IPPROTO_IPIP: int = _constant("IPPROTO_IPIP")
IPPROTO_IPV6: int = _constant("IPPROTO_IPV6")
IPPROTO_NONE: int = _constant("IPPROTO_NONE")
IPPROTO_PIM: int = _constant("IPPROTO_PIM")
IPPROTO_PUP: int = _constant("IPPROTO_PUP")
IPPROTO_RAW: int = _constant("IPPROTO_RAW")
IPPROTO_ROUTING: int = _constant("IPPROTO_ROUTING")
IPPROTO_RSVP: int = _constant("IPPROTO_RSVP")
IPPROTO_SCTP: int = _constant("IPPROTO_SCTP")
IPPROTO_TCP: int = _constant("IPPROTO_TCP")
IPPROTO_TP: int = _constant("IPPROTO_TP")
IPPROTO_UDP: int = _constant("IPPROTO_UDP")
IPPROTO_UDPLITE: int = _constant("IPPROTO_UDPLITE")
IPV6_CHECKSUM: int = _constant("IPV6_CHECKSUM")
IPV6_DONTFRAG: int = _constant("IPV6_DONTFRAG")
IPV6_DSTOPTS: int = _constant("IPV6_DSTOPTS")
IPV6_HOPLIMIT: int = _constant("IPV6_HOPLIMIT")
IPV6_HOPOPTS: int = _constant("IPV6_HOPOPTS")
IPV6_JOIN_GROUP: int = _constant("IPV6_JOIN_GROUP")
IPV6_LEAVE_GROUP: int = _constant("IPV6_LEAVE_GROUP")
IPV6_MULTICAST_HOPS: int = _constant("IPV6_MULTICAST_HOPS")
IPV6_MULTICAST_IF: int = _constant("IPV6_MULTICAST_IF")
IPV6_MULTICAST_LOOP: int = _constant("IPV6_MULTICAST_LOOP")
IPV6_NEXTHOP: int = _constant("IPV6_NEXTHOP")
IPV6_PATHMTU: int = _constant("IPV6_PATHMTU")
IPV6_PKTINFO: int = _constant("IPV6_PKTINFO")
IPV6_RECVDSTOPTS: int = _constant("IPV6_RECVDSTOPTS")
IPV6_RECVERR: int = _constant("IPV6_RECVERR")
IPV6_RECVHOPLIMIT: int = _constant("IPV6_RECVHOPLIMIT")
IPV6_RECVHOPOPTS: int = _constant("IPV6_RECVHOPOPTS")
IPV6_RECVPATHMTU: int = _constant("IPV6_RECVPATHMTU")
IPV6_RECVPKTINFO: int = _constant("IPV6_RECVPKTINFO")
IPV6_RECVRTHDR: int = _constant("IPV6_RECVRTHDR")
IPV6_RECVTCLASS: int = _constant("IPV6_RECVTCLASS")
IPV6_RTHDR: int = _constant("IPV6_RTHDR")
IPV6_RTHDRDSTOPTS: int = _constant("IPV6_RTHDRDSTOPTS")
IPV6_RTHDR_TYPE_0: int = _constant("IPV6_RTHDR_TYPE_0")
IPV6_TCLASS: int = _constant("IPV6_TCLASS")
IPV6_UNICAST_HOPS: int = _constant("IPV6_UNICAST_HOPS")
IPV6_V6ONLY: int = _constant("IPV6_V6ONLY")
IP_ADD_MEMBERSHIP: int = _constant("IP_ADD_MEMBERSHIP")
IP_ADD_SOURCE_MEMBERSHIP: int = _constant("IP_ADD_SOURCE_MEMBERSHIP")
IP_BIND_ADDRESS_NO_PORT: int = _constant("IP_BIND_ADDRESS_NO_PORT")
IP_BLOCK_SOURCE: int = _constant("IP_BLOCK_SOURCE")
IP_DEFAULT_MULTICAST_LOOP: int = _constant("IP_DEFAULT_MULTICAST_LOOP")
IP_DEFAULT_MULTICAST_TTL: int = _constant("IP_DEFAULT_MULTICAST_TTL")
IP_DROP_MEMBERSHIP: int = _constant("IP_DROP_MEMBERSHIP")
IP_DROP_SOURCE_MEMBERSHIP: int = _constant("IP_DROP_SOURCE_MEMBERSHIP")
IP_FREEBIND: int = _constant("IP_FREEBIND")
IP_HDRINCL: int = _constant("IP_HDRINCL")
IP_MAX_MEMBERSHIPS: int = _constant("IP_MAX_MEMBERSHIPS")
IP_MULTICAST_IF: int = _constant("IP_MULTICAST_IF")
IP_MULTICAST_LOOP: int = _constant("IP_MULTICAST_LOOP")
IP_MULTICAST_TTL: int = _constant("IP_MULTICAST_TTL")
IP_OPTIONS: int = _constant("IP_OPTIONS")
IP_PKTINFO: int = _constant("IP_PKTINFO")
IP_RECVERR: int = _constant("IP_RECVERR")
IP_RECVOPTS: int = _constant("IP_RECVOPTS")
IP_RECVORIGDSTADDR: int = _constant("IP_RECVORIGDSTADDR")
IP_RECVRETOPTS: int = _constant("IP_RECVRETOPTS")
IP_RECVTOS: int = _constant("IP_RECVTOS")
IP_RECVTTL: int = _constant("IP_RECVTTL")
IP_RETOPTS: int = _constant("IP_RETOPTS")
IP_TOS: int = _constant("IP_TOS")
IP_TRANSPARENT: int = _constant("IP_TRANSPARENT")
IP_TTL: int = _constant("IP_TTL")
IP_UNBLOCK_SOURCE: int = _constant("IP_UNBLOCK_SOURCE")
MSG_CMSG_CLOEXEC: int = _constant("MSG_CMSG_CLOEXEC")
MSG_CONFIRM: int = _constant("MSG_CONFIRM")
MSG_CTRUNC: int = _constant("MSG_CTRUNC")
MSG_DONTROUTE: int = _constant("MSG_DONTROUTE")
MSG_DONTWAIT: int = _constant("MSG_DONTWAIT")
MSG_EOR: int = _constant("MSG_EOR")
MSG_ERRQUEUE: int = _constant("MSG_ERRQUEUE")
MSG_FASTOPEN: int = _constant("MSG_FASTOPEN")
MSG_MORE: int = _constant("MSG_MORE")
MSG_NOSIGNAL: int = _constant("MSG_NOSIGNAL")
MSG_OOB: int = _constant("MSG_OOB")
MSG_PEEK: int = _constant("MSG_PEEK")
MSG_TRUNC: int = _constant("MSG_TRUNC")
MSG_WAITALL: int = _constant("MSG_WAITALL")
NI_DGRAM: int = _constant("NI_DGRAM")
NI_IDN: int = _constant("NI_IDN")
NI_MAXHOST: int = _constant("NI_MAXHOST")
NI_MAXSERV: int = _constant("NI_MAXSERV")
NI_NAMEREQD: int = _constant("NI_NAMEREQD")
NI_NOFQDN: int = _constant("NI_NOFQDN")
NI_NUMERICHOST: int = _constant("NI_NUMERICHOST")
NI_NUMERICSERV: int = _constant("NI_NUMERICSERV")
SCM_CREDENTIALS: int = _constant("SCM_CREDENTIALS")
SCM_RIGHTS: int = _constant("SCM_RIGHTS")
SHUT_RD: int = _constant("SHUT_RD")
SHUT_RDWR: int = _constant("SHUT_RDWR")
SHUT_WR: int = _constant("SHUT_WR")
SOL_IP: int = _constant("SOL_IP")
SOL_SOCKET: int = _constant("SOL_SOCKET")
SOL_TCP: int = _constant("SOL_TCP")
SOL_UDP: int = _constant("SOL_UDP")
SOMAXCONN: int = _constant("SOMAXCONN")
SO_ACCEPTCONN: int = _constant("SO_ACCEPTCONN")
SO_BINDTODEVICE: int = _constant("SO_BINDTODEVICE")
SO_BINDTOIFINDEX: int = _constant("SO_BINDTOIFINDEX")
SO_BROADCAST: int = _constant("SO_BROADCAST")
SO_DEBUG: int = _constant("SO_DEBUG")
SO_DOMAIN: int = _constant("SO_DOMAIN")
SO_DONTROUTE: int = _constant("SO_DONTROUTE")
SO_ERROR: int = _constant("SO_ERROR")
SO_INCOMING_CPU: int = _constant("SO_INCOMING_CPU")
SO_KEEPALIVE: int = _constant("SO_KEEPALIVE")
SO_LINGER: int = _constant("SO_LINGER")
SO_MARK: int = _constant("SO_MARK")
SO_OOBINLINE: int = _constant("SO_OOBINLINE")
SO_ORIGINAL_DST: int = _constant("SO_ORIGINAL_DST")
SO_PASSCRED: int = _constant("SO_PASSCRED")
SO_PASSSEC: int = _constant("SO_PASSSEC")
SO_PEERCRED: int = _constant("SO_PEERCRED")
SO_PEERSEC: int = _constant("SO_PEERSEC")
SO_PRIORITY: int = _constant("SO_PRIORITY")
SO_PROTOCOL: int = _constant("SO_PROTOCOL")
SO_RCVBUF: int = _constant("SO_RCVBUF")
SO_RCVLOWAT: int = _constant("SO_RCVLOWAT")
SO_RCVTIMEO: int = _constant("SO_RCVTIMEO")
SO_REUSEADDR: int = _constant("SO_REUSEADDR")
SO_REUSEPORT: int = _constant("SO_REUSEPORT")
SO_SNDBUF: int = _constant("SO_SNDBUF")
SO_SNDLOWAT: int = _constant("SO_SNDLOWAT")
SO_SNDTIMEO: int = _constant("SO_SNDTIMEO")
SO_TYPE: int = _constant("SO_TYPE")
TCP_CONGESTION: int = _constant("TCP_CONGESTION")
TCP_CORK: int = _constant("TCP_CORK")
TCP_DEFER_ACCEPT: int = _constant("TCP_DEFER_ACCEPT")
TCP_FASTOPEN: int = _constant("TCP_FASTOPEN")
TCP_INFO: int = _constant("TCP_INFO")
TCP_KEEPCNT: int = _constant("TCP_KEEPCNT")
TCP_KEEPIDLE: int = _constant("TCP_KEEPIDLE")
TCP_KEEPINTVL: int = _constant("TCP_KEEPINTVL")
TCP_LINGER2: int = _constant("TCP_LINGER2")
TCP_MAXSEG: int = _constant("TCP_MAXSEG")
TCP_MD5SIG: int = _constant("TCP_MD5SIG")
TCP_NODELAY: int = _constant("TCP_NODELAY")
TCP_QUEUE_SEQ: int = _constant("TCP_QUEUE_SEQ")
TCP_QUICKACK: int = _constant("TCP_QUICKACK")
TCP_REPAIR: int = _constant("TCP_REPAIR")
TCP_REPAIR_OPTIONS: int = _constant("TCP_REPAIR_OPTIONS")
TCP_REPAIR_QUEUE: int = _constant("TCP_REPAIR_QUEUE")
TCP_SYNCNT: int = _constant("TCP_SYNCNT")
TCP_THIN_DUPACK: int = _constant("TCP_THIN_DUPACK")
TCP_THIN_LINEAR_TIMEOUTS: int = _constant("TCP_THIN_LINEAR_TIMEOUTS")
TCP_TIMESTAMP: int = _constant("TCP_TIMESTAMP")
TCP_USER_TIMEOUT: int = _constant("TCP_USER_TIMEOUT")
TCP_WINDOW_CLAMP: int = _constant("TCP_WINDOW_CLAMP")

INADDR_ANY: Final = 0
INADDR_BROADCAST: Final = 0xFFFFFFFF
INADDR_LOOPBACK: Final = 0x7F000001
INADDR_UNSPEC_GROUP: Final = 0xE0000000
INADDR_ALLHOSTS_GROUP: Final = 0xE0000001
INADDR_MAX_LOCAL_GROUP: Final = 0xE00000FF
INADDR_NONE: Final = 0xFFFFFFFF
IPPORT_RESERVED: Final = 1024
IPPORT_USERRESERVED: Final = 5000
EBADF: int = _constant("EBADF")
EAGAIN: int = _constant("EAGAIN")
EWOULDBLOCK: int = _constant("EWOULDBLOCK")

has_ipv6: bool = True

error = OSError
timeout = TimeoutError


class gaierror(OSError):
    pass


class herror(OSError):
    pass


# The system's numbers of the families, where they are not Linux's, which AddressFamily has
_INET: int = _constant("AF_INET")
_INET6: int = _constant("AF_INET6")
_UNIX: int = _constant("AF_UNIX")


def _system_family(family):
    if family == 10:
        return _INET6
    return int(family)


def _family(number):
    """AddressFamily's member of the system's number, or the number itself."""
    if number == _INET:
        return AF_INET
    if number == _INET6:
        return AF_INET6
    if number == _UNIX:
        return AF_UNIX
    return AF_UNSPEC if number == 0 else number


def _kind(number):
    if 1 <= number <= 5 or number == 2048 or number == 524288:
        return kind_of(number)
    return number


def _checked(r):
    if r < 0:
        raise os_error(r)
    return r


def _answer(reply):
    """What a function of names gave, or its error."""
    if _failure(reply) != 0:
        raise gaierror(_left(reply), _message(reply))
    r = _left(reply)
    if r < 0:
        raise os_error(r)
    return _data(reply)


def _content(data):
    """The bytes of an object that has some."""
    if isinstance(data, bytes):
        return data
    if isinstance(data, bytearray):
        return bytes(data)
    if hasattr(data, "tobytes"):
        return data.tobytes()
    raise TypeError(f"a bytes-like object is required, not '{type(data).__name__}'")


def _host(host):
    """A host's name as the resolver takes it."""
    if isinstance(host, str):
        try:
            name = host.encode("ascii")
        except UnicodeEncodeError:
            raise UnicodeError("a host name that is not ASCII is not supported by Snakehead yet: give it in its xn-- form") from None
    elif (isinstance(host, bytes) or isinstance(host, bytearray)):
        name = bytes(host)
    else:
        raise TypeError(f"str, bytes or bytearray expected, not {type(host).__name__}")
    if b"\0" in name:
        raise TypeError("host name must not contain null character")
    return name


def _packed(address, family, caller):
    """The system's form of an address."""
    if family == 2 or family == 10:
        if not isinstance(address, tuple):
            raise TypeError(f"{caller}(): AF_INET{'6' if family == 10 else ''} address must be tuple, not {type(address).__name__}")
        n = len(address)
        flow = scope = 0
        if family == 2:
            if n != 2:
                raise TypeError("AF_INET address must be a pair (host, port)")
        else:
            if n < 2 or n > 4:
                raise TypeError("AF_INET6 address must be a tuple (host, port[, flowinfo[, scopeid]])")
            if n > 2:
                flow = address[2]
            if n > 3:
                scope = address[3]
        host = _host(address[0])
        port = address[1]
        if not isinstance(port, int):
            raise TypeError(f"'{type(port).__name__}' object cannot be interpreted as an integer")
        raw = _answer(_resolve(host, _system_family(family)))
        if port < 0 or port > 0xFFFF:
            raise OverflowError(f"{caller}(): port must be 0-65535.")
        if flow < 0 or flow > 0xFFFFF:
            raise OverflowError(f"{caller}(): flowinfo must be 0-1048575.")
        return _internet(raw, port, flow, scope)
    if family == 1:
        if isinstance(address, str):
            path = address.encode("utf-8", "surrogateescape")
        elif (isinstance(address, bytes) or isinstance(address, bytearray)):
            path = bytes(address)
        else:
            raise TypeError(f"a bytes-like object is required, not '{type(address).__name__}'")
        raw = _local(path)
        if not raw:
            raise OSError("AF_UNIX path too long")
        return raw
    raise OSError(f"{caller}(): bad family")


def _address(raw):
    """The address of the system's form: what accept(), recvfrom() and getsockname() give."""
    if not raw:
        return None
    family = _family_of(raw)
    if family == _INET:
        return (_host_of(raw), _number_of(raw, 0))
    if family == _INET6:
        return (_host_of(raw), _number_of(raw, 0), _number_of(raw, 1), _number_of(raw, 2))
    if family == _UNIX:
        path = _path_of(raw)
        return path if path[:1] == b"\0" else path.decode("utf-8", "surrogateescape")
    return (family, raw[2:])


_default_timeout: float = -1.0


def _seconds(value):
    """A timeout as a float, -1 for None."""
    if value is None:
        return -1.0
    if isinstance(value, int) or isinstance(value, float):
        seconds = float(value)
        if seconds != seconds:
            raise ValueError("Invalid value NaN (not a number)")
        if seconds < 0.0:
            raise ValueError("Timeout value out of range")
        if seconds > 9223372036.0:
            raise OverflowError("timestamp out of range for platform time_t")
        return seconds
    raise TypeError(f"'{type(value).__name__}' object cannot be interpreted as an integer or float")


def getdefaulttimeout() -> float | None:
    """getdefaulttimeout() -> timeout

    Returns the default timeout in seconds (float) for new socket objects.
    A value of None indicates that new socket objects have no timeout.
    When the socket module is first imported, the default is None."""
    return None if _default_timeout < 0.0 else _default_timeout


def setdefaulttimeout(timeout: Any, /) -> None:
    """setdefaulttimeout(timeout)

    Set the default timeout in seconds (float) for new socket objects.
    A value of None indicates that new socket objects have no timeout.
    When the socket module is first imported, the default is None."""
    global _default_timeout
    _default_timeout = _seconds(timeout)


def _made_one(family, kind, proto):
    """The reply that has a new descriptor. A system that has no more gets one more chance after a collection, which closes
    the sockets and files that the program let go of."""
    reply = _open(_system_family(family), int(kind), proto)
    if _left(reply) in _NO_MORE:
        _collect()
        reply = _open(_system_family(family), int(kind), proto)
    return reply


_NO_MORE = (-24, -23, -65536 - 10024)   # EMFILE, ENFILE, WSAEMFILE


def _collect():
    import gc

    gc.collect()


class socket(Endpoint):
    """socket(family=AF_INET, type=SOCK_STREAM, proto=0) -> socket object
    socket(family=-1, type=-1, proto=-1, fileno=None) -> socket object

    Open a socket of the given type.  The family argument specifies the
    address family; it defaults to AF_INET.  The type argument specifies
    whether this is a stream (SOCK_STREAM, this is the default)
    or datagram (SOCK_DGRAM) socket.  The protocol argument defaults to 0,
    specifying the default protocol.  Keyword arguments are accepted.
    The socket is created as non-inheritable.

    When a fileno is passed in, family, type and proto are auto-detected,
    unless they are explicitly set.

    A socket object represents one endpoint of a network connection."""

    def __init__(self, family: Any = -1, type: Any = -1, proto: int = -1, fileno: int | None = None) -> None:
        super().__init__()
        self._snk_handle: Any = None
        self._snk_seconds = _default_timeout
        self._io_refs: int = 0
        self._closed: bool = False
        if fileno is None:
            if family == -1:
                family = 2
            if type == -1:
                type = 1
            if proto == -1:
                proto = 0
            reply = _made_one(family, type, proto)
            fd = _left(reply)
            if fd < 0:
                raise os_error(fd)
        else:
            if not isinstance(fileno, int):
                raise TypeError(f"'{fileno.__class__.__name__}' object cannot be interpreted as an integer")
            if fileno < 0:
                raise ValueError("negative file descriptor")
            fd = fileno
            asked = _name(fd, False)
            if _left(asked) < 0 and (family == -1 or _left(asked) == -EBADF):
                raise os_error(_left(asked))
            if family == -1:
                family = _family(_family_of(_data(asked)))
            if type == -1:
                type = _checked(_left(_get_option(fd, SOL_SOCKET, SO_TYPE, 0)))
            if proto == -1:
                proto = _left(_get_option(fd, SOL_SOCKET, SO_PROTOCOL, 0)) if SO_PROTOCOL >= 0 else 0
            reply = _adopt(fd)
        self._snk_family: int = int(family)
        self._snk_type: int = int(type) & ~(2048 | 524288)
        self._snk_proto: int = proto
        self._snk_fd = fd
        self._snk_handle = _made(reply)
        if int(type) & 2048:
            self._snk_seconds = 0.0
        elif self._snk_seconds >= 0.0:
            _checked(_set_blocking(fd, False))

    @property
    def family(self) -> AddressFamily:
        """Read-only access to the address family for this socket."""
        return family_of(self._snk_family)

    @property
    def type(self) -> SocketKind:
        """Read-only access to the socket type."""
        return kind_of(self._snk_type)

    @property
    def proto(self) -> int:
        """the socket protocol"""
        return self._snk_proto

    @property
    def timeout(self) -> float | None:
        """the socket timeout"""
        return self.gettimeout()

    def __enter__(self) -> Self:
        return self

    def __exit__(self, exc_type: Any, exc: Any, tb: Any) -> None:
        if not self._closed:
            self.close()

    def _snk_class_shown(self):
        return "socket.socket"

    def __repr__(self) -> str:
        """Wrap __repr__() to reveal the real class name and socket
        address(es).
        """
        closed = self._closed
        s = "<%s%s fd=%i, family=%s, type=%s, proto=%i" % (
            self._snk_class_shown(), " [closed]" if closed else "", self.fileno(), self._snk_family, self._snk_type, self._snk_proto)
        if not closed:
            try:
                laddr = self.getsockname()
                if laddr:
                    s += ", laddr=%s" % str(laddr)
            except OSError:
                pass
            try:
                raddr = self.getpeername()
                if raddr:
                    s += ", raddr=%s" % str(raddr)
            except OSError:
                pass
        return s + ">"

    # -- its life

    def _real_close(self):
        fd = self._snk_fd
        if fd >= 0:
            self._snk_fd = -1
            handle = self._snk_handle
            self._snk_handle = None
            _checked(_close(handle, False))

    def close(self) -> None:
        """close()

        Close the socket.  It cannot be used after this call."""
        # This function should not reference any globals. See issue #808164.
        self._closed = True
        if self._io_refs <= 0:
            self._real_close()

    def _decref_socketios(self):
        if self._io_refs > 0:
            self._io_refs -= 1
        if self._closed:
            self.close()

    def detach(self) -> int:
        """detach() -> file descriptor

        Close the socket object without closing the underlying file descriptor.
        The object cannot be used after this call, but the file descriptor
        can be reused for other purposes.  The file descriptor is returned.
        """
        self._closed = True
        fd = self._snk_fd
        if fd >= 0:
            self._snk_fd = -1
            handle = self._snk_handle
            self._snk_handle = None
            _close(handle, True)
        return fd

    def dup(self) -> "socket":
        """dup() -> socket object

        Duplicate the socket. Return a new socket object connected to the same
        system resource. The new socket is non-inheritable.
        """
        sock = socket(self._snk_family, self._snk_type, self._snk_proto, fileno=dup(self._snk_fd))
        sock.settimeout(self.gettimeout())
        return sock

    def get_inheritable(self) -> bool:
        """Get the inheritable flag of the socket"""
        return _checked(_inheritable(self._snk_fd, -1)) != 0

    def set_inheritable(self, inheritable: bool) -> None:
        """Set the inheritable flag of the socket"""
        _checked(_inheritable(self._snk_fd, 1 if inheritable else 0))

    # -- its timeout and options

    def gettimeout(self) -> float | None:
        """gettimeout() -> timeout

        Returns the timeout in seconds (float) associated with socket
        operations. A timeout of None indicates that timeouts on socket
        operations are disabled."""
        return None if self._snk_seconds < 0.0 else self._snk_seconds

    def settimeout(self, value: Any, /) -> None:
        """settimeout(timeout)

        Set a timeout on socket operations.  'timeout' can be a float,
        giving in seconds, or None.  Setting a timeout of None disables
        the timeout feature and is equivalent to setblocking(1).
        Setting a timeout of zero is the same as setblocking(0)."""
        seconds = _seconds(value)
        self._snk_seconds = seconds
        _checked(_set_blocking(self._snk_fd, seconds < 0.0))

    def _snk_never_block(self):
        """The descriptor as ssl has it, which waits by itself."""
        _checked(_set_blocking(self._snk_fd, False))

    def setblocking(self, flag: bool, /) -> None:
        """setblocking(flag)

        Set the socket to blocking (flag is true) or non-blocking (false).
        setblocking(True) is equivalent to settimeout(None);
        setblocking(False) is equivalent to settimeout(0.0)."""
        self.settimeout(None if flag else 0.0)

    def getblocking(self) -> bool:
        """getblocking()

        Returns True if socket is in blocking mode, or False if it
        is in non-blocking mode."""
        return self._snk_seconds != 0.0

    def getsockopt(self, level: int, optname: int, buflen: int = 0, /) -> Any:
        """getsockopt(level, option[, buffersize]) -> value

        Get a socket option.  See the Unix manual for level and option.
        If a nonzero buffersize argument is given, the return value is a
        string of that length; otherwise it is an integer."""
        if buflen < 0 or buflen > 1024:
            raise OSError("getsockopt buflen out of range")
        reply = _get_option(self._snk_fd, level, optname, buflen)
        if _failure(reply) != 0:
            raise os_error(_left(reply))
        return _data(reply) if buflen else _left(reply)

    def setsockopt(self, level: int, optname: int, value: Any, optlen: int = -1, /) -> None:
        """setsockopt(level, option, value: int)
        setsockopt(level, option, value: buffer)
        setsockopt(level, option, None, optlen: int)

        Set a socket option.  See the Unix manual for level and option.
        The value argument can either be an integer, a string buffer, or
        None, optlen."""
        if isinstance(value, bool):
            r = _set_option(self._snk_fd, level, optname, 1 if value else 0)
        elif isinstance(value, int) and -0x80000000 <= value <= 0x7FFFFFFF:
            r = _set_option(self._snk_fd, level, optname, int(value))
        elif value is None and optlen >= 0:
            r = _set_option_none(self._snk_fd, level, optname, optlen)
        else:
            r = _set_option_bytes(self._snk_fd, level, optname, _content(value))
        _checked(r)

    # -- connections

    def bind(self, address: Any, /) -> None:
        """bind(address)

        Bind the socket to a local address.  For IP sockets, the address is a
        pair (host, port); the host must refer to the local host. For raw packet
        sockets the address is a tuple (ifname, proto [,pkttype [,hatype [,addr]]])"""
        _checked(_bind(self._snk_fd, _packed(address, self._snk_family, "bind")))

    def listen(self, backlog: int = 128, /) -> None:
        """listen([backlog])

        Enable a server to accept connections.  If backlog is specified, it must be
        at least 0 (if it is lower, it is set to 0); it specifies the number of
        unaccepted connections that the system will allow before refusing new
        connections. If not specified, a default reasonable value is chosen."""
        if backlog > 0x7FFFFFFF:
            raise OverflowError("signed integer is greater than maximum")
        _checked(_listen(self._snk_fd, backlog))

    def _snk_accept_raw(self):
        """The new descriptor and the address."""
        seconds = self._snk_seconds
        until = deadline(seconds)
        collected = False
        while True:
            reply = _accept(self._snk_fd, seconds)
            fd = _left(reply)
            if fd >= 0:
                return fd, _address(_data(reply))
            if fd in _NO_MORE and not collected:
                collected = True
                _collect()
            else:
                seconds = again(fd, seconds, until)

    def accept(self) -> "tuple[socket, Any]":
        """accept() -> (socket object, address info)

        Wait for an incoming connection.  Return a new socket
        representing the connection, and the address of the client.
        For IP sockets, the address info is a pair (hostaddr, port).
        """
        fd, addr = self._snk_accept_raw()
        sock = socket(self._snk_family, self._snk_type, self._snk_proto, fileno=fd)
        # Issue #7995: if no default timeout is set and the listening
        # socket had a (non-zero) timeout, force the new socket in blocking
        # mode to override platform-specific socket flags inheritance.
        if _default_timeout < 0.0 and self._snk_seconds > 0.0:
            sock.setblocking(True)
        return sock, addr

    def _snk_connected(self, address):
        """connect()'s result."""
        raw = _packed(address, self._snk_family, "connect")
        seconds = self._snk_seconds
        until = deadline(seconds)
        r = _connect(self._snk_fd, raw, seconds, False)
        while r == EINTR:
            seconds = again(r, seconds, until)
            r = _connect(self._snk_fd, raw, seconds, True)
        return r

    def connect(self, address: Any, /) -> None:
        """connect(address)

        Connect the socket to a remote address.  For IP sockets, the address
        is a pair (host, port)."""
        r = self._snk_connected(address)
        if r == TIMED_OUT:
            raise TimeoutError("timed out")
        _checked(r)

    def connect_ex(self, address: Any, /) -> int:
        """connect_ex(address) -> errno

        This is like connect(address), but returns an error code (the errno value)
        instead of raising an exception when an error occurs."""
        r = self._snk_connected(address)
        if r == TIMED_OUT:
            return EWOULDBLOCK
        return -65536 - r if r <= -65536 else -r

    def shutdown(self, how: int, /) -> None:
        """shutdown(flag)

        Shut down the reading side of the socket (flag == SHUT_RD), the writing side
        of the socket (flag == SHUT_WR), or both ends (flag == SHUT_RDWR)."""
        _checked(_shutdown(self._snk_fd, how))

    def getsockname(self) -> Any:
        """getsockname() -> address info

        Return the address of the local endpoint. The format depends on the
        address family. For IPv4 sockets, the address info is a pair
        (hostaddr, port). For IPv6 sockets, the address info is a 4-tuple
        (hostaddr, port, flowinfo, scope_id)."""
        reply = _name(self._snk_fd, False)
        _checked(_left(reply))
        return _address(_data(reply))

    def getpeername(self) -> Any:
        """getpeername() -> address info

        Return the address of the remote endpoint.  For IP sockets, the address
        info is a pair (hostaddr, port)."""
        reply = _name(self._snk_fd, True)
        _checked(_left(reply))
        return _address(_data(reply))

    # -- data

    def recv_into(self, buffer: Any, nbytes: int = 0, flags: int = 0) -> int:
        """recv_into(buffer, [nbytes[, flags]]) -> nbytes_read

        A version of recv() that stores its data into a buffer rather than creating
        a new string.  Receive up to buffersize bytes from the socket.  If buffersize
        is not specified (or 0), receive up to the size available in the given buffer.

        See recv() for documentation about the flags."""
        data = self.recv(_room_in(buffer, nbytes, "recv_into"), flags)
        buffer[: len(data)] = data
        return len(data)

    def recvfrom(self, bufsize: int, flags: int = 0, /) -> tuple[bytes, Any]:
        """recvfrom(buffersize[, flags]) -> (data, address info)

        Like recv(buffersize, flags) but also return the sender's address info."""
        if bufsize < 0:
            raise ValueError("negative buffersize in recvfrom")
        seconds = self._snk_seconds
        until = deadline(seconds)
        while True:
            reply = _recvfrom(self._snk_fd, bufsize, flags, seconds)
            r = _left(reply)
            if r >= 0:
                data = _data(reply)
                n = 4 + int.from_bytes(data[:4], sys.byteorder)
                return data[n:], _address(data[4:n])
            seconds = again(r, seconds, until)

    def recvfrom_into(self, buffer: Any, nbytes: int = 0, flags: int = 0) -> tuple[int, Any]:
        """recvfrom_into(buffer[, nbytes[, flags]]) -> (nbytes, address info)

        Like recv_into(buffer[, nbytes[, flags]]) but also return the sender's address info."""
        data, address = self.recvfrom(_room_in(buffer, nbytes, "recvfrom_into"), flags)
        buffer[: len(data)] = data
        return len(data), address

    def recvmsg(self, bufsize: int, ancbufsize: int = 0, flags: int = 0, /) -> tuple[bytes, list[Any], int, Any]:
        """recvmsg(bufsize[, ancbufsize[, flags]]) -> (data, ancdata, msg_flags, address)

        Receive normal data (up to bufsize bytes) and ancillary data from the
        socket.  The ancbufsize argument sets the size in bytes of the
        internal buffer used to receive the ancillary data; it defaults to 0,
        meaning that no ancillary data will be received."""
        if bufsize < 0:
            raise ValueError("negative buffer size in recvmsg()")
        if ancbufsize < 0:
            raise ValueError("invalid ancillary data buffer length")
        seconds = self._snk_seconds
        until = deadline(seconds)
        while True:
            reply = _receive_message(self._snk_fd, bufsize, ancbufsize, flags, seconds)
            r = _left(reply)
            if r >= 0:
                break
            seconds = again(r, seconds, until)
        data = _data(reply)
        shown, named, extra = _three(data, 0)
        at = 12 + named
        ancillary = []
        end = at + extra
        while at < end:
            level, kind, n = _three(data, at)
            ancillary.append((level, kind, data[at + 12 : at + 12 + n]))
            at += 12 + n
        return data[end:], ancillary, shown, _address(data[12 : 12 + named])

    def send(self, data: Any, flags: int = 0, /) -> int:
        """send(data[, flags]) -> count

        Send a data string to the socket.  For the optional flags
        argument, see the Unix manual.  Return the number of bytes
        sent; this may be less than len(data) if the network is busy."""
        return self._snk_send(_content(data), flags)

    def sendall(self, data: Any, flags: int = 0, /) -> None:
        """sendall(data[, flags])

        Send a data string to the socket.  For the optional flags
        argument, see the Unix manual.  This calls send() repeatedly
        until all data is sent.  If an error occurs, it's impossible
        to tell how much data has been sent."""
        self._snk_sendall(_content(data), flags)

    def sendto(self, data: Any, flags_or_address: Any, address: Any = None, /) -> int:
        """sendto(data[, flags], address) -> count

        Like send(data, flags) but allows specifying the destination address.
        For IP sockets, the address is a pair (hostaddr, port)."""
        flags = 0
        if address is None:
            address = flags_or_address
        else:
            flags = flags_or_address
        return self._snk_sent(_content(data), 0, flags, _packed(address, self._snk_family, "sendto"), self._snk_seconds)

    def sendmsg(self, buffers: Any, ancdata: Any = None, flags: int = 0, address: Any = None, /) -> int:
        """sendmsg(buffers[, ancdata[, flags[, address]]]) -> count

        Send normal and ancillary data to the socket, gathering the
        non-ancillary data from a series of buffers and concatenating it into
        a single message."""
        content = b"".join([_content(b) for b in buffers])
        pieces = []
        for level, kind, value in ancdata or ():
            value = _content(value)
            for number in (level, kind, len(value)):
                pieces.append(int(number).to_bytes(4, sys.byteorder, signed=True))
            pieces.append(value)
        to = b"" if address is None else _packed(address, self._snk_family, "sendmsg")
        seconds = self._snk_seconds
        until = deadline(seconds)
        while True:
            r = _send_message(self._snk_fd, content, b"".join(pieces), flags, to, seconds)
            if r >= 0:
                return r
            seconds = again(r, seconds, until)

    def sendfile(self, file: Any, offset: int = 0, count: int | None = None) -> int:
        """sendfile(file[, offset[, count]]) -> sent

        Send a file until EOF is reached and return the total number of bytes which
        were sent.
        *file* must be a regular file object opened in binary mode.
        *offset* tells from where to start reading the file.
        If specified, *count* is the total number of bytes to transmit
        as opposed to sending the file until EOF is reached.
        File position is updated on return or also in case of error in
        which case file.tell() can be used to figure out the number of
        bytes which were sent.
        The socket must be of SOCK_STREAM type.
        Non-blocking sockets are not supported.
        """
        if "b" not in getattr(file, "mode", "b"):
            raise ValueError("file should be opened in binary mode")
        if not self._snk_type & 1:
            raise ValueError("only SOCK_STREAM type sockets are supported")
        if count is not None:
            if not isinstance(count, int):
                raise TypeError("count must be a positive integer (got {!r})".format(count))
            if count <= 0:
                raise ValueError("count must be a positive integer (got {!r})".format(count))
        if self._snk_seconds == 0.0:
            raise ValueError("non-blocking sockets are not supported")
        file.seek(offset)
        total = 0
        try:
            while count is None or total < count:
                data = file.read(65536 if count is None else min(count - total, 65536))
                if not data:
                    break
                at = 0
                while at < len(data):
                    sent = self.send(data[at:] if at else data)
                    at += sent
                    total += sent
            return total
        finally:
            file.seek(offset + total)

    def makefile(self, mode: str = "r", buffering: int | None = None, *, encoding: str | None = None,
                 errors: str | None = None, newline: str | None = None) -> Any:
        """makefile(...) -> an I/O stream connected to the socket

        The arguments are as for io.open() after the filename, except the only
        supported mode values are 'r' (default), 'w', 'b', or a combination of
        those.
        """
        for c in mode:
            if c not in "rwb":
                raise ValueError("invalid mode %r (only r, w, b allowed)" % (mode,))
        writing = "w" in mode
        reading = "r" in mode or not writing
        binary = "b" in mode
        raw = SocketIO(self, ("r" if reading else "") + ("w" if writing else ""))
        self._io_refs += 1
        if buffering is None or buffering < 0:
            buffering = io.DEFAULT_BUFFER_SIZE
        if buffering == 0:
            if not binary:
                raise ValueError("unbuffered streams must be binary")
            return raw
        if reading and writing:
            buffer = _Pair(raw, buffering)
        elif reading:
            buffer = io.BufferedReader(raw, buffering)
        else:
            buffer = io.BufferedWriter(raw, buffering)
        if binary:
            return buffer
        text = io.TextIOWrapper(buffer, encoding, errors, newline)
        text.mode = mode
        return text


SocketType = socket


def _room_in(buffer, nbytes, caller):
    if isinstance(buffer, bytes):
        raise TypeError(f"{caller}() argument 1 must be read-write bytes-like object, not bytes")
    if nbytes < 0:
        raise ValueError(f"negative buffersize in {caller}")
    if nbytes > len(buffer):
        raise ValueError("buffer too small for requested bytes")
    return nbytes or len(buffer)


def _three(data, at):
    return (int.from_bytes(data[at : at + 4], sys.byteorder, signed=True), int.from_bytes(data[at + 4 : at + 8], sys.byteorder, signed=True),
            int.from_bytes(data[at + 8 : at + 12], sys.byteorder, signed=True))


class _Pair(io.BufferedIOBase):
    """makefile("rwb"): io.BufferedRWPair over one SocketIO."""

    def __init__(self, raw, size):
        super().__init__()
        self._snk_raw = raw
        self._snk_reader = io.BufferedReader(raw, size)
        self._snk_writer = io.BufferedWriter(raw, size)

    def __repr__(self) -> str:
        return "<_io.BufferedRWPair object>"

    def __enter__(self) -> Self:
        if self.closed:
            raise ValueError("I/O operation on closed file.")
        return self

    @property
    def closed(self) -> bool:
        return self._snk_raw.closed

    def fileno(self) -> int:
        return self._snk_raw.fileno()

    def readable(self) -> bool:
        return self._snk_reader.readable()

    def writable(self) -> bool:
        return self._snk_writer.writable()

    def seekable(self) -> bool:
        return False

    def read(self, size: int | None = -1, /) -> bytes:
        return self._snk_reader.read(size)

    def read1(self, size: int | None = -1, /) -> bytes:
        return self._snk_reader.read1(size)

    def readline(self, size: int | None = -1, /) -> bytes:
        return self._snk_reader.readline(size)

    def peek(self, size=0):
        return self._snk_reader.peek(size)

    def write(self, data: bytes, /) -> int:
        return self._snk_writer.write(data)

    def flush(self) -> None:
        self._snk_writer.flush()

    def close(self) -> None:
        self._snk_writer.close()


# -- functions ------------------------------------------------------------------------------


def close(fd: int, /) -> None:
    """close(integer) -> None

    Close an integer socket file descriptor.  This is like os.close(), but for
    sockets; on some platforms os.close() won't work for socket file descriptors."""
    _checked(_close_fd(fd))


def dup(fd: int, /) -> int:
    """dup(integer) -> integer

    Duplicate an integer socket file descriptor.  This is like os.dup(), but for
    sockets; on some platforms os.dup() won't work for socket file descriptors."""
    return _checked(_duplicate(fd))


def fromfd(fd: int, family: Any, type: Any, proto: int = 0) -> socket:
    """fromfd(fd, family, type[, proto]) -> socket object

    Create a socket object from a duplicate of the given file
    descriptor.  The remaining arguments are the same as for socket().
    """
    return socket(family, type, proto, dup(fd))


def send_fds(sock: socket, buffers: Any, fds: Any, flags: int = 0, address: Any = None) -> int:
    """send_fds(sock, buffers, fds[, flags[, address]]) -> integer

    Send the list of file descriptors fds over an AF_UNIX socket.
    """
    packed = b"".join([int(fd).to_bytes(4, sys.byteorder, signed=True) for fd in fds])
    return sock.sendmsg(buffers, [(SOL_SOCKET, SCM_RIGHTS, packed)])


def recv_fds(sock: socket, bufsize: int, maxfds: int, flags: int = 0) -> tuple[bytes, list[int], int, Any]:
    """recv_fds(sock, bufsize, maxfds[, flags]) -> (data, list of file
    descriptors, msg_flags, address)

    Receive up to maxfds file descriptors returning the message
    data and a list containing the descriptors.
    """
    fds = []
    msg, ancdata, flags, addr = sock.recvmsg(bufsize, CMSG_LEN(maxfds * 4))
    for level, kind, data in ancdata:
        if level == SOL_SOCKET and kind == SCM_RIGHTS:
            for i in range(0, len(data) - 3, 4):
                fds.append(int.from_bytes(data[i : i + 4], sys.byteorder, signed=True))
    return msg, fds, flags, addr


def _pair_over_tcp(family, type, proto):
    # Origin: https://gist.github.com/4325783, by Geert Jansen.  Public domain.
    if family == 2:
        host = "127.0.0.1"
    elif family == 10:
        host = "::1"
    else:
        raise ValueError("Only AF_INET and AF_INET6 socket address families are supported")
    if type != 1:
        raise ValueError("Only SOCK_STREAM socket type is supported")
    if proto != 0:
        raise ValueError("Only protocol zero is supported")
    lsock = socket(family, type, proto)
    try:
        lsock.bind((host, 0))
        lsock.listen()
        # On IPv6, ignore flow_info and scope_id
        port = lsock.getsockname()[1]
        csock = socket(family, type, proto)
        try:
            csock.setblocking(False)
            try:
                csock.connect((host, port))
            except (BlockingIOError, InterruptedError):
                pass
            csock.setblocking(True)
            ssock, _ = lsock.accept()
        except BaseException:
            csock.close()
            raise
    finally:
        lsock.close()
    # Authenticating avoids using a connection from something else
    # able to connect to {host}:{port} instead of us.
    try:
        if ssock.getsockname() != csock.getpeername() or csock.getsockname() != ssock.getpeername():
            raise ConnectionError("Unexpected peer connection")
    except BaseException:
        ssock.close()
        csock.close()
        raise
    return ssock, csock


def socketpair(family: Any = None, type: Any = 1, proto: int = 0) -> tuple[socket, socket]:
    """socketpair([family[, type[, proto]]]) -> (socket object, socket object)
    Create a pair of socket objects from the sockets returned by the platform
    socketpair() function.
    The arguments are the same as for socket() except the default family is AF_UNIX
    if defined on the platform; otherwise, the default is AF_INET.
    """
    if sys.platform == "win32":
        return _pair_over_tcp(2 if family is None else family, type, proto)
    if family is None:
        family = 1
    reply = _pair(_system_family(family), int(type), proto)
    _checked(_left(reply))
    both = _data(reply)
    return (socket(family, type, proto, int.from_bytes(both[:8], sys.byteorder)),
            socket(family, type, proto, int.from_bytes(both[8:], sys.byteorder)))


def gethostname() -> str:
    """gethostname() -> string

    Return the current host name."""
    reply = _hostname()
    _checked(_left(reply))
    return _data(reply).decode("utf-8", "surrogateescape")


def gethostbyname(hostname: str, /) -> str:
    """gethostbyname(host) -> address

    Return the IP address (a string of the form '255.255.255.255') for a host."""
    return _host_of(_answer(_resolve(_host(hostname), 2)))


def _entry(reply):
    if _failure(reply) != 0:
        raise herror(_left(reply), _message(reply))
    words = _data(reply).decode("utf-8", "surrogateescape").split("\0")
    end = words.index("", 1)
    return words[0], words[1:end], words[end + 1 : -1]


def gethostbyname_ex(hostname: str, /) -> tuple[str, list[str], list[str]]:
    """gethostbyname_ex(host) -> (name, aliaslist, addresslist)

    Return the true host name, a list of aliases, and a list of IP addresses,
    for a host.  The host argument is a string giving a host name or IP number."""
    name = _host(hostname)
    return _entry(_host_entry(_answer(_resolve(name, 2)), name, False))


def gethostbyaddr(ip_address: str, /) -> tuple[str, list[str], list[str]]:
    """gethostbyaddr(host) -> (name, aliaslist, addresslist)

    Return the true host name, a list of aliases, and a list of IP addresses,
    for a host.  The host argument is a string giving a host name or IP number."""
    name = _host(ip_address)
    return _entry(_host_entry(_answer(_resolve(name, 0)), name, True))


def getservbyname(servicename: str, protocolname: str = "", /) -> int:
    """getservbyname(servicename[, protocolname]) -> integer

    Return a port number from a service name and protocol name.
    The optional protocol name, if given, should be 'tcp' or 'udp',
    otherwise any protocol will match."""
    port = _service_port(servicename.encode(), protocolname.encode())
    if port < 0:
        raise OSError("service/proto not found")
    return port


def getservbyport(port: int, protocolname: str = "", /) -> str:
    """getservbyport(port[, protocolname]) -> string

    Return the service name from a port number and protocol name.
    The optional protocol name, if given, should be 'tcp' or 'udp',
    otherwise any protocol will match."""
    if port < 0 or port > 0xFFFF:
        raise OverflowError("getservbyport: port must be 0-65535.")
    name = _service_name(port, protocolname.encode())
    if not name:
        raise OSError("port/proto not found")
    return name.decode()


def getprotobyname(protocolname: str, /) -> int:
    """getprotobyname(name) -> integer

    Return the protocol number for the named protocol.  (Rarely used.)"""
    n = _protocol_number(protocolname.encode())
    if n < 0:
        raise OSError("protocol not found")
    return n


def _swapped(x, size):
    if x < 0:
        raise ValueError("Cannot convert negative int")
    if x >> (8 * size):
        raise OverflowError(f"Python int too large for C uint{size * 8}_t")
    return int.from_bytes(x.to_bytes(size, "big"), sys.byteorder)


def ntohs(x: int, /) -> int:
    """Convert a 16-bit unsigned integer from network to host byte order."""
    return _swapped(x, 2)


def ntohl(x: int, /) -> int:
    """Convert a 32-bit unsigned integer from network to host byte order."""
    return _swapped(x, 4)


def htons(x: int, /) -> int:
    """Convert a 16-bit unsigned integer from host to network byte order."""
    return _swapped(x, 2)


def htonl(x: int, /) -> int:
    """Convert a 32-bit unsigned integer from host to network byte order."""
    return _swapped(x, 4)


def inet_aton(ip_addr: str, /) -> bytes:
    """Convert an IP address in string format (123.45.67.89) to the 32-bit packed binary format used in low-level network functions."""
    packed = _aton(ip_addr.encode())
    if not packed:
        raise OSError("illegal IP address string passed to inet_aton")
    return packed


def inet_ntoa(packed_ip: Any, /) -> str:
    """Convert an IP address from 32-bit packed binary format to string format."""
    packed = _content(packed_ip)
    if len(packed) != 4:
        raise OSError("packed IP wrong length for inet_ntoa")
    return _ntop(_INET, packed)


def inet_pton(address_family: Any, ip_string: str, /) -> bytes:
    """inet_pton(af, ip) -> packed IP address string

    Convert an IP address from string format to a packed string suitable
    for use with low-level network functions."""
    reply = _pton(_system_family(address_family), ip_string.encode())
    r = _left(reply)
    if r == 0:
        raise OSError("illegal IP address string passed to inet_pton")
    _checked(r)
    return _data(reply)


def inet_ntop(address_family: Any, packed_ip: Any, /) -> str:
    """inet_ntop(af, packed_ip) -> string formatted IP address

    Convert a packed IP address of the given family to string format."""
    packed = _content(packed_ip)
    if address_family != 2 and address_family != 10:
        raise ValueError(f"unknown address family {int(address_family)}")
    if len(packed) != (4 if address_family == 2 else 16):
        raise ValueError("invalid length of packed IP address string")
    return _ntop(_system_family(address_family), packed)


def if_nameindex() -> list[tuple[int, str]]:
    """if_nameindex()

    Returns a list of network interface information (index, name) tuples."""
    reply = _interfaces()
    _checked(_left(reply))
    data = _data(reply)
    out = []
    at = 0
    while at < len(data):
        end = data.index(b"\0", at + 4)
        out.append((int.from_bytes(data[at : at + 4], sys.byteorder), data[at + 4 : end].decode("utf-8", "surrogateescape")))
        at = end + 1
    return out


def if_nametoindex(oname: str, /) -> int:
    """Returns the interface index corresponding to the interface name if_name."""
    n = _interface_number(oname.encode("utf-8", "surrogateescape"))
    if n == 0:
        raise OSError(19, "No such device")
    return n


def if_indextoname(index: int, /) -> str:
    """Returns the interface name corresponding to the interface index if_index."""
    reply = _interface_name(index)
    _checked(_left(reply))
    return _data(reply).decode("utf-8", "surrogateescape")


def CMSG_LEN(length: int, /) -> int:
    """CMSG_LEN(length) -> control message length

    Return the total length, without trailing padding, of an ancillary
    data item with associated data of the given length."""
    if length < 0 or length > 0x7FFFFFFF:
        raise OverflowError("CMSG_LEN() argument out of range")
    return _message_space(length, False)


def CMSG_SPACE(length: int, /) -> int:
    """CMSG_SPACE(length) -> buffer size

    Return the buffer size needed for recvmsg() to receive an ancillary
    data item with associated data of the given length, along with any
    trailing padding."""
    if length < 0 or length > 0x7FFFFFFF:
        raise OverflowError("CMSG_SPACE() argument out of range")
    return _message_space(length, True)


def getfqdn(name: str = "") -> str:
    """Get fully qualified domain name from name.

    An empty argument is interpreted as meaning the local host.

    First the hostname returned by gethostbyaddr() is checked, then
    possibly existing aliases. In case no FQDN is available and `name`
    was given, it is returned unchanged. If `name` was empty, '0.0.0.0' or '::',
    hostname from gethostname() is returned.
    """
    name = name.strip()
    if not name or name in ("0.0.0.0", "::"):
        name = gethostname()
    try:
        hostname, aliases, _ = gethostbyaddr(name)
    except OSError:
        return name
    for one in [hostname, *aliases]:
        if "." in one:
            return one
    return hostname


class _Default:
    pass


_GLOBAL_DEFAULT_TIMEOUT: Any = _Default()


def create_connection(address: Any, timeout: Any = _GLOBAL_DEFAULT_TIMEOUT, source_address: Any = None, *,
                      all_errors: bool = False) -> socket:
    """Connect to *address* and return the socket object.

    Convenience function.  Connect to *address* (a 2-tuple ``(host,
    port)``) and return the socket object.  Passing the optional
    *timeout* parameter will set the timeout on the socket instance
    before attempting to connect.  If no *timeout* is supplied, the
    global default timeout setting returned by :func:`getdefaulttimeout`
    is used.  If *source_address* is set it must be a tuple of (host, port)
    for the socket to bind as a source address before making the connection.
    A host of '' or port 0 tells the OS to use the default. When a connection
    cannot be created, raises the last error if *all_errors* is False,
    and an ExceptionGroup of all errors if *all_errors* is True.

    Snakehead: all_errors=True is refused, as no ExceptionGroup is made here yet.
    """
    if all_errors:
        raise NotImplementedError("create_connection(all_errors=True) is not supported by Snakehead yet")
    host, port = address
    exceptions = []
    for af, socktype, proto, _, sa in getaddrinfo(host, port, 0, 1):
        sock = None
        try:
            sock = socket(af, socktype, proto)
            if timeout is not _GLOBAL_DEFAULT_TIMEOUT:
                sock.settimeout(timeout)
            if source_address:
                sock.bind(source_address)
            sock.connect(sa)
            return sock
        except OSError as exc:
            exceptions.clear()  # raise only the last error
            exceptions.append(exc)
            if sock is not None:
                sock.close()
    if exceptions:
        raise exceptions[0]
    raise OSError("getaddrinfo returns an empty list")


def has_dualstack_ipv6() -> bool:
    """Return True if the platform supports creating a SOCK_STREAM socket
    which can handle both AF_INET and AF_INET6 (IPv4 / IPv6) connections.
    """
    try:
        with socket(10, 1) as sock:
            sock.setsockopt(IPPROTO_IPV6, IPV6_V6ONLY, 0)
            return True
    except OSError:
        return False


def create_server(address: Any, *, family: Any = 2, backlog: int | None = None, reuse_port: bool = False,
                  dualstack_ipv6: bool = False) -> socket:
    """Convenience function which creates a SOCK_STREAM type socket
    bound to *address* (a 2-tuple (host, port)) and return the socket
    object.

    *family* should be either AF_INET or AF_INET6.
    *backlog* is the queue size passed to socket.listen().
    *reuse_port* dictates whether to use the SO_REUSEPORT socket option.
    *dualstack_ipv6*: if true and the platform supports it, it will
    create an AF_INET6 socket able to accept both IPv4 or IPv6
    connections. When false it will explicitly disable this option on
    platforms that enable it by default (e.g. Linux).

    >>> with create_server(('', 8000)) as server:
    ...     while True:
    ...         conn, addr = server.accept()
    ...         # handle new connection
    """
    if reuse_port and SO_REUSEPORT < 0:
        raise ValueError("SO_REUSEPORT not supported on this platform")
    if dualstack_ipv6:
        if not has_dualstack_ipv6():
            raise ValueError("dualstack_ipv6 not supported on this platform")
        if family != 10:
            raise ValueError("dualstack_ipv6 requires AF_INET6 family")
    sock = socket(family, 1)
    try:
        # (not on Windows, where another socket is then free to bind() on the same address)
        if sys.platform != "win32":
            sock.setsockopt(SOL_SOCKET, SO_REUSEADDR, 1)
        if reuse_port and (family == 2 or family == 10):
            sock.setsockopt(SOL_SOCKET, SO_REUSEPORT, 1)
        if family == 10:
            sock.setsockopt(IPPROTO_IPV6, IPV6_V6ONLY, 0 if dualstack_ipv6 else 1)
        try:
            sock.bind(address)
        except OSError as err:
            raise OSError(err.errno, "%s (while attempting to bind on address %r)" % (err.strerror, address)) from None
        if backlog is None:
            sock.listen()
        else:
            sock.listen(backlog)
        return sock
    except OSError:
        sock.close()
        raise


def getaddrinfo(host: Any, port: Any, family: Any = 0, type: Any = 0, proto: int = 0, flags: int = 0) -> list[Any]:
    """Resolve host and port into list of address info entries.

    Translate the host/port argument into a sequence of 5-tuples that contain
    all the necessary arguments for creating a socket connected to that service.
    host is a domain name, a string representation of an IPv4/v6 address or
    None. port is a string service name such as 'http', a numeric port number or
    None. By passing None as the value of host and port, you can pass NULL to
    the underlying C API.

    The family, type and proto arguments can be optionally specified in order to
    narrow the list of addresses returned. Passing zero as a value for each of
    these arguments selects the full range of results.
    """
    name = b"" if host is None else _host(host)
    if port is None:
        service = b""
    elif isinstance(port, int):
        service = str(int(port)).encode()
    elif isinstance(port, str):
        service = port.encode()
    elif isinstance(port, bytes):
        service = port
    else:
        raise OSError("Int or String expected")
    data = _answer(_getaddrinfo(name, host is None, service, port is None, _system_family(family), int(type), proto, flags))
    out = []
    at = 0
    while at < len(data):
        af, kind, protocol = _three(data, at)
        named, size, _ = _three(data + b"\0\0\0\0", at + 12)
        at += 20
        canonical = data[at : at + named].decode("utf-8", "surrogateescape")
        at += named
        out.append((_family(af), _kind(kind), protocol, canonical, _address(data[at : at + size])))
        at += size
    return out


def getnameinfo(sockaddr: Any, flags: int, /) -> tuple[str, str]:
    """getnameinfo(sockaddr, flags) --> (host, port)

    Get host and port for a sockaddr."""
    if not isinstance(sockaddr, tuple):
        raise TypeError("getnameinfo() argument 1 must be a tuple")
    n = len(sockaddr)
    if n < 2 or n > 4:
        raise TypeError("getnameinfo(): illegal sockaddr argument")
    host, port = sockaddr[0], sockaddr[1]
    flow = sockaddr[2] if n > 2 else 0
    if flow < 0 or flow > 0xFFFFF:
        raise OverflowError("getnameinfo(): flowinfo must be 0-1048575.")
    found = getaddrinfo(host, port, 0, 2, 0, AI_NUMERICHOST)
    if len(found) > 1:
        raise OSError("sockaddr resolved to multiple addresses")
    family = int(found[0][0])
    if family == 2 and n != 2:
        raise OSError("IPv4 sockaddr must be 2 tuple")
    raw = _internet(_answer(_resolve(_host(host), _system_family(family))), port, flow, sockaddr[3] if n > 3 else 0)
    name, service = _answer(_getnameinfo(raw, flags)).split(b"\0")
    return name.decode(), service.decode()
