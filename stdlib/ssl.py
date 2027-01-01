# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
# mypy: disable-error-code="empty-body"
"""This module provides some more Pythonic support for SSL.

Object types:

  SSLSocket -- subtype of socket.socket which does SSL over the socket

Exceptions:

  SSLError -- exception raised for I/O errors

Functions:

  cert_time_to_seconds -- convert time string used for certificate
                          notBefore and notAfter functions to integer
                          seconds past the Epoch (the time values
                          returned from time.time())

  get_server_certificate (addr, ssl_version, ca_certs, timeout) -- Retrieve the
                          certificate from the server at the specified
                          address and return it as a PEM-encoded string


Integer constants:

SSL_ERROR_ZERO_RETURN
SSL_ERROR_WANT_READ
SSL_ERROR_WANT_WRITE
SSL_ERROR_WANT_X509_LOOKUP
SSL_ERROR_SYSCALL
SSL_ERROR_SSL
SSL_ERROR_WANT_CONNECT

SSL_ERROR_EOF
SSL_ERROR_INVALID_ERROR_CODE

The following group define certificate requirements that one side is
allowing/requiring from the other side:

CERT_NONE - no certificates from the other side are required (or will
            be looked at if provided)
CERT_OPTIONAL - certificates are not required, but if provided will be
                validated, and if validation fails, the connection will
                also fail
CERT_REQUIRED - certificates are required, and will be validated, and
                if validation fails, the connection will also fail

Snakehead: the system's OpenSSL 3, which snakehead build links into a program that imports this module
(docs/design/socket.md; runtime/native/ssl.cpp calls it). OP_* and VERIFY_* are plain ints, and a message has no
"(_ssl.c:1000)" at its end. Not there: SSLObject, MemoryBIO and wrap_bio(), sni_callback, pre-shared keys, load_dh_params(). SSLCertVerificationError
is no ValueError, as a class here has one built-in base.

The classes, the checks and the messages are those of CPython 3.14's Lib/ssl.py and Modules/_ssl.c.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: the context's and the
connection's logic in Python, over functions of the runtime's.
"""

import base64
import os
import sys
from collections.abc import Callable
from typing import Any, Final

from snakehead import cpp
from snakehead_files import check_signals, os_error
from snakehead_sockets import SOCK_STREAM, deadline
from snakehead_tls import (ALERT_DESCRIPTION_ACCESS_DENIED, ALERT_DESCRIPTION_BAD_CERTIFICATE,
                           ALERT_DESCRIPTION_BAD_CERTIFICATE_HASH_VALUE, ALERT_DESCRIPTION_BAD_CERTIFICATE_STATUS_RESPONSE,
                           ALERT_DESCRIPTION_BAD_RECORD_MAC, ALERT_DESCRIPTION_CERTIFICATE_EXPIRED,
                           ALERT_DESCRIPTION_CERTIFICATE_REVOKED, ALERT_DESCRIPTION_CERTIFICATE_UNKNOWN,
                           ALERT_DESCRIPTION_CERTIFICATE_UNOBTAINABLE, ALERT_DESCRIPTION_CLOSE_NOTIFY,
                           ALERT_DESCRIPTION_DECODE_ERROR, ALERT_DESCRIPTION_DECOMPRESSION_FAILURE,
                           ALERT_DESCRIPTION_DECRYPT_ERROR, ALERT_DESCRIPTION_HANDSHAKE_FAILURE,
                           ALERT_DESCRIPTION_ILLEGAL_PARAMETER, ALERT_DESCRIPTION_INSUFFICIENT_SECURITY,
                           ALERT_DESCRIPTION_INTERNAL_ERROR, ALERT_DESCRIPTION_NO_RENEGOTIATION,
                           ALERT_DESCRIPTION_PROTOCOL_VERSION, ALERT_DESCRIPTION_RECORD_OVERFLOW,
                           ALERT_DESCRIPTION_UNEXPECTED_MESSAGE, ALERT_DESCRIPTION_UNKNOWN_CA,
                           ALERT_DESCRIPTION_UNKNOWN_PSK_IDENTITY, ALERT_DESCRIPTION_UNRECOGNIZED_NAME,
                           ALERT_DESCRIPTION_UNSUPPORTED_CERTIFICATE, ALERT_DESCRIPTION_UNSUPPORTED_EXTENSION,
                           ALERT_DESCRIPTION_USER_CANCELLED, CERT_NONE, CERT_OPTIONAL, CERT_REQUIRED, PROTOCOL_SSLv23,
                           PROTOCOL_TLS, PROTOCOL_TLS_CLIENT, PROTOCOL_TLS_SERVER, PROTOCOL_TLSv1, PROTOCOL_TLSv1_1,
                           PROTOCOL_TLSv1_2, SSL_ERROR_EOF, SSL_ERROR_INVALID_ERROR_CODE, SSL_ERROR_SSL, SSL_ERROR_SYSCALL,
                           SSL_ERROR_WANT_CONNECT, SSL_ERROR_WANT_READ, SSL_ERROR_WANT_WRITE, SSL_ERROR_WANT_X509_LOOKUP,
                           SSL_ERROR_ZERO_RETURN, AlertDescription, Purpose, SSLErrorNumber, TLSVersion, VerifyMode,
                           _SSLMethod, method_of, mode_of, version_of)
from socket import _GLOBAL_DEFAULT_TIMEOUT, create_connection, inet_aton, socket
from time import monotonic

__all__ = ["ALERT_DESCRIPTION_ACCESS_DENIED", "ALERT_DESCRIPTION_BAD_CERTIFICATE",
           "ALERT_DESCRIPTION_BAD_CERTIFICATE_HASH_VALUE", "ALERT_DESCRIPTION_BAD_CERTIFICATE_STATUS_RESPONSE",
           "ALERT_DESCRIPTION_BAD_RECORD_MAC", "ALERT_DESCRIPTION_CERTIFICATE_EXPIRED",
           "ALERT_DESCRIPTION_CERTIFICATE_REVOKED", "ALERT_DESCRIPTION_CERTIFICATE_UNKNOWN",
           "ALERT_DESCRIPTION_CERTIFICATE_UNOBTAINABLE", "ALERT_DESCRIPTION_CLOSE_NOTIFY",
           "ALERT_DESCRIPTION_DECODE_ERROR", "ALERT_DESCRIPTION_DECOMPRESSION_FAILURE",
           "ALERT_DESCRIPTION_DECRYPT_ERROR", "ALERT_DESCRIPTION_HANDSHAKE_FAILURE",
           "ALERT_DESCRIPTION_ILLEGAL_PARAMETER", "ALERT_DESCRIPTION_INSUFFICIENT_SECURITY",
           "ALERT_DESCRIPTION_INTERNAL_ERROR", "ALERT_DESCRIPTION_NO_RENEGOTIATION",
           "ALERT_DESCRIPTION_PROTOCOL_VERSION", "ALERT_DESCRIPTION_RECORD_OVERFLOW",
           "ALERT_DESCRIPTION_UNEXPECTED_MESSAGE", "ALERT_DESCRIPTION_UNKNOWN_CA",
           "ALERT_DESCRIPTION_UNKNOWN_PSK_IDENTITY", "ALERT_DESCRIPTION_UNRECOGNIZED_NAME",
           "ALERT_DESCRIPTION_UNSUPPORTED_CERTIFICATE", "ALERT_DESCRIPTION_UNSUPPORTED_EXTENSION",
           "ALERT_DESCRIPTION_USER_CANCELLED", "AlertDescription", "CERT_NONE", "CERT_OPTIONAL", "CERT_REQUIRED",
           "CHANNEL_BINDING_TYPES", "CertificateError", "DER_cert_to_PEM_cert", "DefaultVerifyPaths", "HAS_ALPN",
           "HAS_ECDH", "HAS_NEVER_CHECK_COMMON_NAME", "HAS_NPN", "HAS_PHA", "HAS_PSK", "HAS_SNI", "HAS_SSLv2",
           "HAS_SSLv3", "HAS_TLSv1", "HAS_TLSv1_1", "HAS_TLSv1_2", "HAS_TLSv1_3", "OPENSSL_VERSION",
           "OPENSSL_VERSION_INFO", "OPENSSL_VERSION_NUMBER", "OP_ALL", "OP_CIPHER_SERVER_PREFERENCE",
           "OP_ENABLE_KTLS", "OP_ENABLE_MIDDLEBOX_COMPAT", "OP_IGNORE_UNEXPECTED_EOF", "OP_LEGACY_SERVER_CONNECT",
           "OP_NO_COMPRESSION", "OP_NO_RENEGOTIATION", "OP_NO_SSLv2", "OP_NO_SSLv3", "OP_NO_TICKET", "OP_NO_TLSv1",
           "OP_NO_TLSv1_1", "OP_NO_TLSv1_2", "OP_NO_TLSv1_3", "OP_SINGLE_DH_USE", "OP_SINGLE_ECDH_USE",
           "PEM_FOOTER", "PEM_HEADER", "PEM_cert_to_DER_cert", "PROTOCOL_SSLv23", "PROTOCOL_TLS",
           "PROTOCOL_TLS_CLIENT", "PROTOCOL_TLS_SERVER", "PROTOCOL_TLSv1", "PROTOCOL_TLSv1_1", "PROTOCOL_TLSv1_2",
           "Purpose", "RAND_add", "RAND_bytes", "RAND_status", "SSLCertVerificationError", "SSLContext",
           "SSLEOFError", "SSLError", "SSLErrorNumber", "SSLSession", "SSLSocket", "SSLSyscallError",
           "SSLWantReadError", "SSLWantWriteError", "SSLZeroReturnError", "SSL_ERROR_EOF",
           "SSL_ERROR_INVALID_ERROR_CODE", "SSL_ERROR_SSL", "SSL_ERROR_SYSCALL", "SSL_ERROR_WANT_CONNECT",
           "SSL_ERROR_WANT_READ", "SSL_ERROR_WANT_WRITE", "SSL_ERROR_WANT_X509_LOOKUP", "SSL_ERROR_ZERO_RETURN",
           "TLSVersion", "VERIFY_ALLOW_PROXY_CERTS", "VERIFY_CRL_CHECK_CHAIN", "VERIFY_CRL_CHECK_LEAF",
           "VERIFY_DEFAULT", "VERIFY_X509_PARTIAL_CHAIN", "VERIFY_X509_STRICT", "VERIFY_X509_TRUSTED_FIRST",
           "VerifyMode", "cert_time_to_seconds", "create_default_context", "get_default_verify_paths",
           "get_protocol_name", "get_server_certificate", "socket_error", "_SSLMethod",
           "_create_unverified_context", "_create_default_https_context", "_create_stdlib_context"]


# The runtime's (runtime/include/snakehead/native.hpp)


@cpp("snakehead::ssl::failure", allocates=None)
def _failure(reply: Any) -> int: ...


@cpp("snakehead::ssl::message", allocates=None)
def _message(reply: Any) -> str: ...


@cpp("snakehead::ssl::data", allocates=None)
def _data(reply: Any) -> bytes: ...


@cpp("snakehead::ssl::left", allocates=None)
def _left(reply: Any) -> int: ...


@cpp("snakehead::ssl::made", allocates=None)
def _made(reply: Any) -> Any: ...


@cpp("snakehead::ssl::new_context", raises=False, allocates="allocates a reply")
def _new_context(protocol: int) -> Any: ...


@cpp("snakehead::ssl::setting", allocates=None)
def _setting(context: Any, which: int) -> int: ...


@cpp("snakehead::ssl::set", allocates=None)
def _set(context: Any, which: int, value: int) -> bool: ...


@cpp("snakehead::ssl::set_ciphers", allocates="allocates a reply")
def _set_ciphers(context: Any, list: bytes) -> Any: ...


@cpp("snakehead::ssl::get_ciphers", allocates="allocates a reply")
def _get_ciphers(context: Any) -> Any: ...


@cpp("snakehead::ssl::load_cert_chain", waits=True, allocates="allocates a reply")
def _load_cert_chain(context: Any, certificate: bytes, key: bytes, password: bytes, has_password: bool) -> Any: ...


@cpp("snakehead::ssl::load_verify_locations", waits=True, allocates="allocates a reply")
def _load_verify_locations(context: Any, file: bytes, directory: bytes) -> Any: ...


@cpp("snakehead::ssl::add_certificates", allocates="allocates a reply")
def _add_certificates(context: Any, data: bytes, pem: bool) -> Any: ...


@cpp("snakehead::ssl::set_default_verify_paths", allocates="allocates a reply")
def _set_default_verify_paths(context: Any) -> Any: ...


@cpp("snakehead::ssl::default_verify_paths", raises=False, allocates="allocates a reply")
def _default_verify_paths() -> Any: ...


@cpp("snakehead::ssl::store", allocates="allocates a reply")
def _store(context: Any, words: bool, numbers: bool) -> Any: ...


@cpp("snakehead::ssl::set_alpn", allocates=None)
def _set_alpn(context: Any, protocols: bytes) -> bool: ...


@cpp("snakehead::ssl::set_curve", allocates="allocates a reply")
def _set_curve(context: Any, name: bytes) -> Any: ...


@cpp("snakehead::ssl::set_keylog", allocates="allocates a reply")
def _set_keylog(context: Any, name: bytes) -> Any: ...


@cpp("snakehead::ssl::wrap", allocates="allocates a reply")
def _wrap(context: Any, fd: int, server: bool, hostname: bytes, check: bool, later: bool) -> Any: ...


@cpp("snakehead::ssl::handshake", waits=True, allocates="allocates a reply")
def _handshake(connection: Any, timeout: float) -> Any: ...


@cpp("snakehead::ssl::read", waits=True, allocates="allocates a reply")
def _read(connection: Any, size: int, timeout: float) -> Any: ...


@cpp("snakehead::ssl::write", waits=True, allocates="allocates a reply")
def _write(connection: Any, data: bytes, at: int, timeout: float) -> Any: ...


@cpp("snakehead::ssl::shut", waits=True, allocates="allocates a reply")
def _shut(connection: Any, timeout: float) -> Any: ...


@cpp("snakehead::ssl::pending", waits=True, allocates=None)
def _pending(connection: Any) -> int: ...


@cpp("snakehead::ssl::about", waits=True, allocates="allocates a reply")
def _about(connection: Any, which: int) -> Any: ...


@cpp("snakehead::ssl::peer", waits=True, allocates="allocates a reply")
def _peer(connection: Any, words: bool) -> Any: ...


@cpp("snakehead::ssl::chain", waits=True, allocates="allocates a reply")
def _chain(connection: Any, verified: bool) -> Any: ...


@cpp("snakehead::ssl::binding", waits=True, allocates="allocates a reply")
def _binding(connection: Any) -> Any: ...


@cpp("snakehead::ssl::ask_certificate", waits=True, allocates="allocates a reply")
def _ask_certificate(connection: Any) -> Any: ...


@cpp("snakehead::ssl::session", waits=True, allocates="allocates a reply")
def _session(connection: Any) -> Any: ...


@cpp("snakehead::ssl::use_session", waits=True, allocates="allocates a reply")
def _use_session(connection: Any, of: Any) -> Any: ...


@cpp("snakehead::ssl::session_reused", waits=True, allocates=None)
def _session_reused(connection: Any) -> bool: ...


@cpp("snakehead::ssl::session_about", allocates="allocates a reply")
def _session_about(of: Any) -> Any: ...


@cpp("snakehead::ssl::version", raises=False, allocates="allocates a str")
def _version() -> str: ...


@cpp("snakehead::ssl::version_number", raises=False, allocates=None)
def _version_number() -> int: ...


@cpp("snakehead::ssl::random", raises=False, allocates="allocates a reply")
def _random(size: int) -> Any: ...


@cpp("snakehead::ssl::random_ready", raises=False, allocates=None)
def _random_ready() -> bool: ...


@cpp("snakehead::ssl::add_random", raises=False, allocates=None)
def _add_random(data: bytes, entropy: float) -> None: ...


@cpp("snakehead::ssl::decode_file", raises=False, allocates="allocates a reply")
def _decode_file(name: bytes) -> Any: ...


@cpp("snakehead::ssl::system_certificates", raises=False, allocates="allocates a reply")
def _system_certificates(name: bytes) -> Any: ...


OP_ALL: Final = 0x80000050
OP_CIPHER_SERVER_PREFERENCE: Final = 0x400000
OP_ENABLE_KTLS: Final = 0x8
OP_ENABLE_MIDDLEBOX_COMPAT: Final = 0x100000
OP_IGNORE_UNEXPECTED_EOF: Final = 0x80
OP_LEGACY_SERVER_CONNECT: Final = 0x4
OP_NO_COMPRESSION: Final = 0x20000
OP_NO_RENEGOTIATION: Final = 0x40000000
OP_NO_SSLv2: Final = 0x0
OP_NO_SSLv3: Final = 0x2000000
OP_NO_TICKET: Final = 0x4000
OP_NO_TLSv1: Final = 0x4000000
OP_NO_TLSv1_1: Final = 0x10000000
OP_NO_TLSv1_2: Final = 0x8000000
OP_NO_TLSv1_3: Final = 0x20000000
OP_SINGLE_DH_USE: Final = 0x0
OP_SINGLE_ECDH_USE: Final = 0x0
VERIFY_ALLOW_PROXY_CERTS: Final = 0x40
VERIFY_CRL_CHECK_CHAIN: Final = 0xc
VERIFY_CRL_CHECK_LEAF: Final = 0x4
VERIFY_DEFAULT: Final = 0x0
VERIFY_X509_PARTIAL_CHAIN: Final = 0x80000
VERIFY_X509_STRICT: Final = 0x20
VERIFY_X509_TRUSTED_FIRST: Final = 0x8000

HAS_SNI: bool = True
HAS_ECDH: bool = True
HAS_NPN: bool = False
HAS_ALPN: bool = True
HAS_SSLv2: bool = False
HAS_SSLv3: bool = False
HAS_TLSv1: bool = True
HAS_TLSv1_1: bool = True
HAS_TLSv1_2: bool = True
HAS_TLSv1_3: bool = True
HAS_PSK: bool = False
HAS_PHA: bool = True
HAS_NEVER_CHECK_COMMON_NAME: bool = True

CHANNEL_BINDING_TYPES = ["tls-unique"]

OPENSSL_VERSION: str = _version()
OPENSSL_VERSION_NUMBER: int = _version_number()
OPENSSL_VERSION_INFO: Any = (OPENSSL_VERSION_NUMBER >> 28, (OPENSSL_VERSION_NUMBER >> 20) & 0xFF, (OPENSSL_VERSION_NUMBER >> 12) & 0xFF,
                             (OPENSSL_VERSION_NUMBER >> 4) & 0xFF, OPENSSL_VERSION_NUMBER & 0xF)

socket_error = OSError  # keep that public name in module namespace


class SSLError(OSError):
    """An error occurred in the SSL implementation."""

    library = None
    reason = None

    def __str__(self) -> str:
        if isinstance(self.strerror, str):
            return self.strerror
        return str(self.args)


class SSLZeroReturnError(SSLError):
    """SSL/TLS session closed cleanly."""


class SSLWantReadError(SSLError):
    """Non-blocking SSL socket needs to read more data
    before the requested operation can be completed."""


class SSLWantWriteError(SSLError):
    """Non-blocking SSL socket needs to write more data
    before the requested operation can be completed."""


class SSLSyscallError(SSLError):
    """System error when attempting SSL operation."""


class SSLEOFError(SSLError):
    """SSL/TLS connection terminated abruptly."""


class SSLCertVerificationError(SSLError):
    """A certificate could not be verified."""

    verify_code = None
    verify_message = None


CertificateError = SSLCertVerificationError


def _words(data):
    """The words that the binding put into a bytes."""
    out = []
    at = 0
    while at < len(data):
        n = int.from_bytes(data[at : at + 4], sys.byteorder)
        out.append(data[at + 4 : at + 4 + n])
        at += 4 + n
    return out


_KINDS = {2: SSLWantReadError, 3: SSLWantWriteError, 5: SSLSyscallError, 6: SSLZeroReturnError, 8: SSLEOFError}


def _raised(reply):
    """The exception of a reply that failed."""
    code = _left(reply)
    message = _message(reply)
    if code == -100:
        return TimeoutError(message)
    if code == -1:
        return ValueError(message)
    if code == -2:
        return SSLError(message)
    if code <= -1000:
        return os_error(code + 1000)
    words = _words(_data(reply))
    if len(words) == 4 and words[2]:
        e = SSLCertVerificationError(code, message)
        e.verify_code = int(words[3])
        e.verify_message = words[2].decode()
    elif code in _KINDS:
        e = _KINDS[code](code, message)
    else:
        e = SSLError(code, message)
    if len(words) == 4:
        e.library = words[0].decode() or None
        e.reason = words[1].decode() or None
    return e


def _good(reply):
    if _failure(reply) != 0:
        raise _raised(reply)
    return reply


# -- certificates ------------------------------------------------------------------------------


class _Reader:
    def __init__(self, data):
        self._snk_words = _words(data)
        self._snk_at = 0

    def _snk_word(self):
        w = self._snk_words[self._snk_at]
        self._snk_at += 1
        return w

    def _snk_text(self):
        return self._snk_word().decode("utf-8", "replace")

    def _snk_count(self):
        return int(self._snk_word())

    def _snk_name(self):
        sets = []
        for _ in range(self._snk_count()):
            pairs = []
            for _ in range(self._snk_count()):
                kind = self._snk_text()
                pairs.append((kind, self._snk_text()))
            sets.append(tuple(pairs))
        return tuple(sets)

    def _snk_uris(self):
        out = []
        for _ in range(self._snk_count()):
            out.append(self._snk_text())
        return tuple(out)


def _certificate(data):
    """A certificate as the dict that getpeercert() gives."""
    r = _Reader(data)
    out = {}
    out["subject"] = r._snk_name()
    out["issuer"] = r._snk_name()
    out["version"] = r._snk_count()
    out["serialNumber"] = r._snk_text()
    out["notBefore"] = r._snk_text()
    out["notAfter"] = r._snk_text()
    names = []
    for _ in range(r._snk_count()):
        kind = r._snk_text()
        names.append((kind, r._snk_name() if kind == "DirName" else r._snk_text()))
    if names:
        out["subjectAltName"] = tuple(names)
    for key in ("OCSP", "caIssuers", "crlDistributionPoints"):
        uris = r._snk_uris()
        if uris:
            out[key] = uris
    return out


def _ciphers(data):
    words = _words(data)
    out = []
    for i in range(0, len(words), 11):
        w = [x.decode() for x in words[i : i + 11]]
        out.append({"id": int(w[0]), "name": w[1], "protocol": w[2], "description": w[3], "strength_bits": int(w[4]), "alg_bits": int(w[5]),
                    "aead": w[6] == "1", "symmetric": w[7], "digest": w[8] or None, "kea": w[9], "auth": w[10]})
    return out


class DefaultVerifyPaths:
    def __init__(self, cafile, capath, openssl_cafile_env, openssl_cafile, openssl_capath_env, openssl_capath):
        self.cafile = cafile
        self.capath = capath
        self.openssl_cafile_env = openssl_cafile_env
        self.openssl_cafile = openssl_cafile
        self.openssl_capath_env = openssl_capath_env
        self.openssl_capath = openssl_capath

    def __repr__(self) -> str:
        return (f"DefaultVerifyPaths(cafile={self.cafile!r}, capath={self.capath!r}, openssl_cafile_env={self.openssl_cafile_env!r}, "
                f"openssl_cafile={self.openssl_cafile!r}, openssl_capath_env={self.openssl_capath_env!r}, openssl_capath={self.openssl_capath!r})")


def get_default_verify_paths() -> DefaultVerifyPaths:
    """Return paths to default cafile and capath.
    """
    parts = [w.decode() for w in _words(_data(_default_verify_paths()))]
    # environment vars shadow paths
    cafile = os.environ.get(parts[0], parts[1])
    capath = os.environ.get(parts[2], parts[3])
    return DefaultVerifyPaths(cafile if os.path.isfile(cafile) else None, capath if os.path.isdir(capath) else None,
                              parts[0], parts[1], parts[2], parts[3])


def _path(path):
    if isinstance(path, str):
        return path.encode("utf-8", "surrogateescape")
    if isinstance(path, bytes):
        return path
    return os.fspath(path).encode("utf-8", "surrogateescape")


# -- a context ---------------------------------------------------------------------------------


class SSLSession:
    def __init__(self, handle):
        self._snk_handle = handle
        self._snk_words = _words(_data(_session_about(handle)))

    @property
    def time(self) -> int:
        """Session creation time (seconds since epoch)."""
        return int(self._snk_words[0])

    @property
    def timeout(self) -> int:
        """Session timeout (delta in seconds)."""
        return int(self._snk_words[1])

    @property
    def ticket_lifetime_hint(self) -> int:
        """Ticket life time hint."""
        return int(self._snk_words[2])

    @property
    def has_ticket(self) -> bool:
        """Does the session contain a ticket?"""
        return self._snk_words[3] != b"0"

    @property
    def id(self) -> bytes:
        """Session ID."""
        return self._snk_words[4]

    def __eq__(self, other: object) -> bool:
        return isinstance(other, SSLSession) and self.id == other.id

    def __hash__(self) -> int:
        return hash(self.id)


class SSLContext:
    """An SSLContext holds various SSL-related configuration options and
    data, such as certificates and possibly a private key."""

    def __init__(self, protocol: Any = 2) -> None:
        number = int(protocol)
        if number not in (2, 3, 4, 5, 16, 17):
            raise ValueError(f"invalid or unsupported protocol version {number}")
        self._snk_protocol = number
        self._snk_context: Any = _made(_good(_new_context(number)))
        self._snk_check = number == 16
        self._snk_later = False
        self._snk_keylog = None

    @property
    def protocol(self) -> _SSLMethod:
        return method_of(self._snk_protocol)

    @property
    def options(self) -> int:
        return _setting(self._snk_context, 0)

    @options.setter
    def options(self, value: int) -> None:
        if value < 0:
            raise OverflowError("can't convert negative int to unsigned")
        _set(self._snk_context, 0, value)

    def _snk_version(self, which, value):
        number = int(value)
        if number not in (-2, -1, 768, 769, 770, 771, 772):
            raise ValueError("Unsupported TLS/SSL version 0x%x" % number)
        if self._snk_protocol not in (2, 16, 17):
            raise ValueError("The context's protocol doesn't support modification of highest and lowest version.")
        # (OpenSSL's 0 is the lowest or the highest there is; the other end is written as a version)
        if which == 1:
            number = 0 if number == -2 else 772 if number == -1 else number
        else:
            number = 0 if number == -1 else 769 if number == -2 else number
        if not _set(self._snk_context, which, number):
            raise ValueError("Unsupported protocol version 0x%x" % number)

    @property
    def minimum_version(self) -> TLSVersion:
        n = _setting(self._snk_context, 1)
        return version_of(n if n else -2)

    @minimum_version.setter
    def minimum_version(self, value: TLSVersion) -> None:
        if int(value) == 768:
            self.options &= ~OP_NO_SSLv3
        self._snk_version(1, value)

    @property
    def maximum_version(self) -> TLSVersion:
        n = _setting(self._snk_context, 2)
        return version_of(n if n else -1)

    @maximum_version.setter
    def maximum_version(self, value: TLSVersion) -> None:
        self._snk_version(2, value)

    @property
    def verify_mode(self) -> VerifyMode:
        n = _setting(self._snk_context, 3)
        return mode_of(0 if not n & 1 else 2 if n & 2 else 1)

    @verify_mode.setter
    def verify_mode(self, value: VerifyMode) -> None:
        number = int(value)
        if number not in (0, 1, 2):
            raise ValueError("invalid value for verify_mode")
        if number == 0 and self._snk_check:
            raise ValueError("Cannot set verify_mode to CERT_NONE when check_hostname is enabled.")
        _set(self._snk_context, 3, (0, 1, 3)[number])

    @property
    def verify_flags(self) -> int:
        return _setting(self._snk_context, 4)

    @verify_flags.setter
    def verify_flags(self, value: int) -> None:
        _set(self._snk_context, 4, value)

    @property
    def check_hostname(self) -> bool:
        return self._snk_check

    @check_hostname.setter
    def check_hostname(self, value: bool) -> None:
        self._snk_check = bool(value)
        if value and _setting(self._snk_context, 3) == 0:
            _set(self._snk_context, 3, 3)

    @property
    def hostname_checks_common_name(self) -> bool:
        return not _setting(self._snk_context, 5) & 32

    @hostname_checks_common_name.setter
    def hostname_checks_common_name(self, value: bool) -> None:
        flags = _setting(self._snk_context, 5)
        _set(self._snk_context, 5, flags & ~32 if value else flags | 32)

    @property
    def security_level(self) -> int:
        """The current security level."""
        return _setting(self._snk_context, 6)

    @property
    def num_tickets(self) -> int:
        """Control the number of TLSv1.3 session tickets."""
        return _setting(self._snk_context, 7)

    @num_tickets.setter
    def num_tickets(self, value: int) -> None:
        if value < 0:
            raise ValueError("value must be non-negative")
        if self._snk_protocol != 17:
            raise ValueError("SSLContext is not a server context.")
        if not _set(self._snk_context, 7, value):
            raise ValueError("failed to set num tickets.")

    @property
    def post_handshake_auth(self) -> bool:
        return self._snk_later

    @post_handshake_auth.setter
    def post_handshake_auth(self, value: bool) -> None:
        self._snk_later = bool(value)
        _set(self._snk_context, 8, 1 if value else 0)

    @property
    def keylog_filename(self) -> Any:
        return self._snk_keylog

    @keylog_filename.setter
    def keylog_filename(self, value: Any) -> None:
        self._snk_keylog = None
        _good(_set_keylog(self._snk_context, b"" if value is None else _path(value)))
        self._snk_keylog = value

    @property
    def sni_callback(self) -> Any:
        return None

    @sni_callback.setter
    def sni_callback(self, value: Any) -> None:
        if value is not None:
            raise NotImplementedError("SSLContext.sni_callback is not supported by Snakehead yet")

    def set_ciphers(self, cipherlist: str, /) -> None:
        _good(_set_ciphers(self._snk_context, cipherlist.encode()))

    def get_ciphers(self) -> list[Any]:
        return _ciphers(_data(_get_ciphers(self._snk_context)))

    def set_alpn_protocols(self, alpn_protocols: Any) -> None:
        protos = b""
        for protocol in alpn_protocols:
            b = protocol.encode("ascii")
            if len(b) == 0 or len(b) > 255:
                raise SSLError("ALPN protocols must be 1 to 255 in length")
            protos += bytes([len(b)]) + b
        if not _set_alpn(self._snk_context, protos):
            raise MemoryError()

    def set_ecdh_curve(self, name: str, /) -> None:
        _good(_set_curve(self._snk_context, name.encode()))

    def load_cert_chain(self, certfile: Any, keyfile: Any = None, password: Any = None) -> None:
        if callable(password):
            password = password()
            if not isinstance(password, (str, bytes, bytearray)):
                raise TypeError("password callback must return a string")
        if isinstance(password, str):
            password = password.encode()
        elif password is not None:
            if not isinstance(password, (bytes, bytearray)):
                raise TypeError("password should be a string or callable")
            password = bytes(password)
        cert = _path(certfile)
        _good(_load_cert_chain(self._snk_context, cert, cert if keyfile is None else _path(keyfile), password or b"", password is not None))

    def load_verify_locations(self, cafile: Any = None, capath: Any = None, cadata: Any = None) -> None:
        if cafile is None and capath is None and cadata is None:
            raise TypeError("cafile, capath and cadata cannot be all omitted")
        if cadata is not None:
            if isinstance(cadata, str):
                try:
                    data = cadata.encode("ascii")
                except UnicodeEncodeError:
                    raise TypeError("cadata should be an ASCII string or a bytes-like object") from None
                pem = True
            elif isinstance(cadata, (bytes, bytearray)):
                data = bytes(cadata)
                pem = False
            else:
                raise TypeError("cadata should be an ASCII string or a bytes-like object")
            if not data:
                raise ValueError("Empty certificate data")
            _good(_add_certificates(self._snk_context, data, pem))
        if cafile is not None or capath is not None:
            _good(_load_verify_locations(self._snk_context, b"" if cafile is None else _path(cafile), b"" if capath is None else _path(capath)))

    def set_default_verify_paths(self) -> None:
        _good(_set_default_verify_paths(self._snk_context))

    def load_default_certs(self, purpose: Purpose = Purpose.SERVER_AUTH) -> None:
        if sys.platform == "win32":
            for storename in ("CA", "ROOT"):
                words = _words(_data(_system_certificates(storename.encode())))
                for i in range(0, len(words), 3):
                    if words[i] == b"1" or purpose.oid in words[i + 1].decode().split():
                        _add_certificates(self._snk_context, words[i + 2], False)
        elif sys.platform == "linux":
            paths = get_default_verify_paths()
            # RHEL 8 and below, Fedora 33 and below
            if (paths.openssl_cafile_env not in os.environ and not os.path.isfile(paths.openssl_cafile)
                    and os.path.isfile("/etc/pki/tls/cert.pem")):
                self.load_verify_locations(cafile="/etc/pki/tls/cert.pem")
            if (paths.openssl_capath_env not in os.environ and not os.path.isdir(paths.openssl_capath)
                    and os.path.isdir("/etc/pki/tls/certs")):
                self.load_verify_locations(capath="/etc/pki/tls/certs")
        self.set_default_verify_paths()

    def cert_store_stats(self) -> dict[str, Any]:
        words = _words(_data(_store(self._snk_context, False, True)))
        return {"x509": int(words[0]), "crl": int(words[1]), "x509_ca": int(words[2])}

    def get_ca_certs(self, binary_form: bool = False) -> list[Any]:
        """Returns a list of dicts with information of loaded CA certs.

        If the optional argument is True, returns a DER-encoded copy of the CA
        certificate."""
        words = _words(_data(_store(self._snk_context, not binary_form, False)))
        return words if binary_form else [_certificate(w) for w in words]

    def wrap_socket(self, sock: socket, server_side: bool = False, do_handshake_on_connect: bool = True, suppress_ragged_eofs: bool = True,
                    server_hostname: Any = None, session: Any = None) -> "SSLSocket":
        return SSLSocket(sock, server_side, do_handshake_on_connect, suppress_ragged_eofs, server_hostname, self, session)


def create_default_context(purpose: Purpose = Purpose.SERVER_AUTH, *, cafile: Any = None, capath: Any = None, cadata: Any = None) -> SSLContext:
    """Create a SSLContext object with default settings.

    NOTE: The protocol and settings may change anytime without prior
          deprecation. The values represent a fair balance between maximum
          compatibility and security.
    """
    server = purpose == Purpose.CLIENT_AUTH
    context = SSLContext(17 if server else 16)

    # `VERIFY_X509_PARTIAL_CHAIN` makes OpenSSL's chain building behave more
    # like RFC 3280 and 5280, which specify that chain building stops with the
    # first trust anchor, even if that anchor is not self-signed.
    #
    # `VERIFY_X509_STRICT` makes OpenSSL more conservative about the
    # certificates it accepts, including "disabling workarounds for
    # some broken certificates."
    context.verify_flags |= VERIFY_X509_PARTIAL_CHAIN | VERIFY_X509_STRICT
    _loaded(context, purpose, cafile, capath, cadata)
    return context


def _loaded(context, purpose, cafile, capath, cadata):
    if cafile or capath or cadata:
        context.load_verify_locations(cafile, capath, cadata)
    elif context.verify_mode != 0:
        # no explicit cafile, capath or cadata but the verify mode is
        # CERT_OPTIONAL or CERT_REQUIRED. Let's try to load default system
        # root CA certificates for the given purpose. This may fail silently.
        context.load_default_certs(purpose)
    keylogfile = os.environ.get("SSLKEYLOGFILE")
    if keylogfile:
        context.keylog_filename = keylogfile


def _create_unverified_context(protocol: Any = None, *, cert_reqs: Any = 0, check_hostname: bool = False, purpose: Purpose = Purpose.SERVER_AUTH,
                               certfile: Any = None, keyfile: Any = None, cafile: Any = None, capath: Any = None, cadata: Any = None) -> SSLContext:
    """Create a SSLContext object for Python stdlib modules

    All Python stdlib modules shall use this function to create SSLContext
    objects in order to keep common settings in one place. The configuration
    is less restrict than create_default_context()'s to increase backward
    compatibility.
    """
    if protocol is None:
        protocol = 17 if purpose == Purpose.CLIENT_AUTH else 16
    context = SSLContext(protocol)
    context.check_hostname = check_hostname
    if cert_reqs is not None:
        context.verify_mode = mode_of(int(cert_reqs))
    if check_hostname:
        context.check_hostname = True
    if keyfile and not certfile:
        raise ValueError("certfile must be specified")
    if certfile or keyfile:
        context.load_cert_chain(certfile, keyfile)
    _loaded(context, purpose, cafile, capath, cadata)
    return context


# Used by http.client if no context is explicitly passed.
def _create_default_https_context() -> SSLContext:
    return create_default_context()


def _create_stdlib_context(protocol: Any = None, *, cert_reqs: Any = 0, cafile: Any = None) -> SSLContext:
    return _create_unverified_context(protocol, cert_reqs=cert_reqs, cafile=cafile)


# -- a connection --------------------------------------------------------------------------------


class SSLSocket(socket):
    """This class implements a subtype of socket.socket that wraps
    the underlying OS socket in an SSL context when necessary, and
    provides read and write methods over that channel. """

    # The descriptor never blocks while _snk_tls is there: the binding waits.

    def __init__(self, sock: Any = None, server_side: bool = False, do_handshake_on_connect: bool = True, suppress_ragged_eofs: bool = True,
                 server_hostname: Any = None, context: Any = None, session: Any = None) -> None:
        if not isinstance(context, SSLContext):
            raise TypeError("SSLSocket does not have a public constructor. Instances are returned by SSLContext.wrap_socket().")
        if sock.type != SOCK_STREAM:
            raise NotImplementedError("only stream sockets are supported")
        if server_side:
            if server_hostname:
                raise ValueError("server_hostname can only be specified in client mode")
            if session is not None:
                raise ValueError("session can only be specified in client mode")
        if context.check_hostname and not server_hostname:
            raise ValueError("check_hostname requires server_hostname")
        timeout = sock.gettimeout()
        self._snk_tls: Any = None
        self._session: Any = session
        super().__init__(int(sock.family), int(sock.type), sock.proto, sock.fileno())
        sock.detach()
        # Now SSLSocket is responsible for closing the file descriptor.
        try:
            self._context = context
            self.server_side = server_side
            if isinstance(server_hostname, (bytes, bytearray)):
                server_hostname = server_hostname.decode("ascii")
            if server_hostname is not None:
                if server_hostname == "" or server_hostname.startswith("."):
                    raise ValueError("server_hostname cannot be an empty string or start with a leading dot.")
                if not server_hostname.isascii():
                    raise UnicodeError("a host name that is not ASCII is not supported by Snakehead yet: give it in its xn-- form")
            self.server_hostname = server_hostname
            self.do_handshake_on_connect = do_handshake_on_connect
            self.suppress_ragged_eofs = suppress_ragged_eofs

            # See if we are connected
            try:
                self.getpeername()
                connected = True
            except OSError as e:
                if not isinstance(e, OSError) or e.errno not in _NOT_CONNECTED:
                    raise
                connected = False
            if not connected:
                self.settimeout(0.0)
                try:
                    early = super().recv(1)
                except OSError:
                    early = b""
                if early:
                    # This prevents pending data sent to the socket before it was
                    # closed from escaping to the caller who could otherwise
                    # presume it came through a successful TLS connection.
                    reason = "Closed before TLS handshake with data in recv buffer."
                    error = SSLError(107, reason)
                    error.reason = reason
                    raise error
            self.settimeout(timeout)
            self._connected = connected
            if connected:
                self._snk_wrap()
                if do_handshake_on_connect:
                    if timeout == 0.0:
                        # non-blocking
                        raise ValueError("do_handshake_on_connect should not be specified for non-blocking sockets")
                    self.do_handshake()
        except BaseException:
            try:
                self.close()
            except OSError:
                pass
            raise

    def _snk_class_shown(self):
        return "ssl.SSLSocket"

    def _snk_wrap(self):
        """The connection's part of OpenSSL."""
        context = self._context
        name = b"" if self.server_hostname is None else self.server_hostname.encode("ascii")
        tls = _made(_good(_wrap(context._snk_context, self._snk_fd, self.server_side, name, context.check_hostname, context.post_handshake_auth)))
        if self._session is not None:
            _good(_use_session(tls, self._session._snk_handle))
        self._snk_tls = tls
        self.settimeout(self.gettimeout())

    def settimeout(self, value: Any, /) -> None:
        super().settimeout(value)
        if self._snk_tls is not None:
            self._snk_never_block()

    def _snk_call(self, call):
        """call(seconds) until no signal interrupts it; its reply."""
        seconds = self._snk_seconds
        until = deadline(seconds)
        while True:
            reply = call(seconds)
            if _failure(reply) == 0:
                return reply
            if _left(reply) != -101:
                raise _raised(reply)
            check_signals()
            if seconds > 0.0:
                seconds = max(until - monotonic(), 0.000001)

    @property
    def context(self) -> SSLContext:
        """The SSLContext that is currently in use."""
        return self._context

    @property
    def session(self) -> Any:
        """The SSLSession for client socket."""
        if self._snk_tls is None:
            return None
        handle = _made(_session(self._snk_tls))
        return None if handle is None else SSLSession(handle)

    @session.setter
    def session(self, session: Any) -> None:
        self._session = session
        if self._snk_tls is not None:
            if not isinstance(session, SSLSession):
                raise TypeError("Value is not a SSLSession.")
            if self.server_side:
                raise ValueError("Cannot set session for server-side SSLSocket.")
            if self.version() is not None:
                raise ValueError("Cannot set session after handshake.")
            _good(_use_session(self._snk_tls, session._snk_handle))

    @property
    def session_reused(self) -> Any:
        """Was the client session reused during handshake"""
        return None if self._snk_tls is None else _session_reused(self._snk_tls)

    def dup(self) -> socket:
        raise NotImplementedError("Can't dup() %s instances" % self.__class__.__name__)

    def _check_connected(self):
        if not self._connected:
            # getpeername() will raise ENOTCONN if the socket is really
            # not connected; note that we can be connected even without
            # _connected being set, e.g. if connect() first returned
            # EAGAIN.
            self.getpeername()

    def read(self, len: int = 1024, buffer: Any = None) -> Any:
        """Read up to LEN bytes and return them.
        Return zero-length string on EOF."""
        tls = self._snk_tls
        if tls is None:
            raise ValueError("Read on closed or unwrapped SSL socket.")
        if len < 0:
            raise ValueError("size should not be negative")
        try:
            data = _data(self._snk_call(lambda seconds: _read(tls, len, seconds)))
        except SSLEOFError:
            if not self.suppress_ragged_eofs:
                raise
            data = b""
        if buffer is None:
            return data
        n = data.__len__()
        buffer[:n] = data
        return n

    def write(self, data: Any) -> int:
        """Write DATA to the underlying SSL channel.  Returns
        number of bytes of DATA actually transmitted."""
        return self._snk_written(bytes(data), 0)

    def _snk_written(self, data, at):
        tls = self._snk_tls
        if tls is None:
            raise ValueError("Write on closed or unwrapped SSL socket.")
        return _left(self._snk_call(lambda seconds: _write(tls, data, at, seconds)))

    def getpeercert(self, binary_form: bool = False) -> Any:
        """Returns a formatted version of the data in the certificate provided
        by the other end of the SSL channel.

        Return None if no certificate was provided, {} if a certificate was
        provided, but not validated."""
        self._check_connected()
        reply = _peer(self._snk_tls, not binary_form)
        state = _left(reply)
        if state == 0:
            raise ValueError("handshake not done yet")
        if state == 1:
            return None
        if binary_form:
            return _data(reply)
        return _certificate(_data(reply)) if state == 3 else {}

    def get_verified_chain(self) -> list[bytes]:
        """Returns verified certificate chain provided by the other
        end of the SSL channel as a list of DER-encoded bytes."""
        return _words(_data(_chain(self._snk_tls, True)))

    def get_unverified_chain(self) -> list[bytes]:
        """Returns raw certificate chain provided by the other
        end of the SSL channel as a list of DER-encoded bytes."""
        return _words(_data(_chain(self._snk_tls, False)))

    def _snk_about(self, which):
        return [] if self._snk_tls is None else _words(_data(_about(self._snk_tls, which)))

    def selected_npn_protocol(self) -> Any:
        return None

    def selected_alpn_protocol(self) -> Any:
        """Return the next protocol negotiated by ALPN, or None."""
        words = self._snk_about(2)
        return words[0].decode() if words else None

    def cipher(self) -> Any:
        """Return the currently selected cipher as a 3-tuple ``(name,
        ssl_version, secret_bits)``."""
        words = self._snk_about(1)
        return (words[0].decode(), words[1].decode(), int(words[2])) if words else None

    def shared_ciphers(self) -> Any:
        """Return a list of ciphers shared by the client during the handshake or
        None if this is not a valid server connection."""
        if self._snk_tls is None or not self.server_side:
            return None
        words = [w.decode() for w in self._snk_about(4)]
        out = []
        for i in range(0, len(words), 11):
            out.append((words[i + 1], words[i + 2], int(words[i + 4])))
        return out

    def compression(self) -> Any:
        """Return the current compression algorithm in use, or ``None`` if
        compression was not negotiated or not supported by one of the peers."""
        words = self._snk_about(3)
        return words[0].decode() if words else None

    def version(self) -> Any:
        """Return a string identifying the protocol version used by the
        current SSL channel, or None."""
        words = self._snk_about(0)
        return words[0].decode() if words else None

    def pending(self) -> int:
        """Return the number of bytes that can be read immediately."""
        return 0 if self._snk_tls is None else _pending(self._snk_tls)

    def _snk_no_flags(self, flags, what):
        if flags != 0:
            raise ValueError("non-zero flags not allowed in calls to %s() on %s" % (what, self.__class__))

    def recv(self, bufsize: int, flags: int = 0, /) -> bytes:
        if self._snk_tls is None:
            return super().recv(bufsize, flags)
        self._snk_no_flags(flags, "recv")
        return self.read(bufsize)

    def recv_into(self, buffer: Any, nbytes: int = 0, flags: int = 0) -> int:
        if self._snk_tls is None:
            return super().recv_into(buffer, nbytes, flags)
        self._snk_no_flags(flags, "recv_into")
        return self.read(nbytes or len(buffer) or 1024, buffer)

    def recvfrom(self, bufsize: int, flags: int = 0, /) -> tuple[bytes, Any]:
        if self._snk_tls is None:
            return super().recvfrom(bufsize, flags)
        raise ValueError("recvfrom not allowed on instances of %s" % self.__class__)

    def recvfrom_into(self, buffer: Any, nbytes: int = 0, flags: int = 0) -> tuple[int, Any]:
        if self._snk_tls is None:
            return super().recvfrom_into(buffer, nbytes, flags)
        raise ValueError("recvfrom_into not allowed on instances of %s" % self.__class__)

    def recvmsg(self, bufsize: int, ancbufsize: int = 0, flags: int = 0, /) -> tuple[bytes, list[Any], int, Any]:
        raise NotImplementedError("recvmsg not allowed on instances of %s" % self.__class__)

    # (what send(), sendall(), sendfile() and a makefile() write by: Endpoint's)

    def _snk_send(self, data: bytes, flags: int) -> int:
        if self._snk_tls is None:
            return super()._snk_send(data, flags)
        self._snk_no_flags(flags, "send")
        return self._snk_written(data, 0)

    def _snk_sendall(self, data: bytes, flags: int) -> None:
        if self._snk_tls is None:
            super()._snk_sendall(data, flags)
            return
        self._snk_no_flags(flags, "sendall")
        at = 0
        while at < len(data):
            at += self._snk_written(data, at)

    def sendto(self, data: Any, flags_or_address: Any, address: Any = None, /) -> int:
        if self._snk_tls is None:
            return super().sendto(data, flags_or_address, address)
        raise ValueError("sendto not allowed on instances of %s" % self.__class__)

    def sendmsg(self, buffers: Any, ancdata: Any = None, flags: int = 0, address: Any = None, /) -> int:
        # Ensure programs don't send data unencrypted if they try to
        # use this method.
        raise NotImplementedError("sendmsg not allowed on instances of %s" % self.__class__)

    def shutdown(self, how: int, /) -> None:
        self._snk_tls = None
        super().shutdown(how)

    def unwrap(self) -> socket:
        """Start the SSL shutdown handshake."""
        tls = self._snk_tls
        if tls is None:
            raise ValueError("No SSL wrapper around " + str(self))
        self._snk_call(lambda seconds: _shut(tls, seconds))
        self._snk_tls = None
        self.settimeout(self.gettimeout())
        return self

    def verify_client_post_handshake(self) -> None:
        if self._snk_tls is None:
            raise ValueError("No SSL wrapper around " + str(self))
        _good(_ask_certificate(self._snk_tls))

    def _real_close(self):
        self._snk_tls = None
        super()._real_close()

    def do_handshake(self, block: bool = False) -> None:
        """Start the SSL/TLS handshake."""
        self._check_connected()
        tls = self._snk_tls
        timeout = self.gettimeout()
        try:
            if timeout == 0.0 and block:
                self.settimeout(None)
            self._snk_call(lambda seconds: _handshake(tls, seconds))
        finally:
            self.settimeout(timeout)

    def _real_connect(self, addr, connect_ex):
        if self.server_side:
            raise ValueError("can't connect in server-side mode")
        # Here we assume that the socket is client-side, and not
        # connected at the time of the call.  We connect it, then wrap it.
        if self._connected or self._snk_tls is not None:
            raise ValueError("attempt to connect already-connected SSLSocket!")
        try:
            if connect_ex:
                rc = super().connect_ex(addr)
            else:
                rc = 0
                super().connect(addr)
            if not rc:
                self._snk_wrap()
                self._connected = True
                if self.do_handshake_on_connect:
                    self.do_handshake()
            return rc
        except (OSError, ValueError):
            self._snk_tls = None
            raise

    def connect(self, address: Any, /) -> None:
        """Connects to remote ADDR, and then wraps the connection in
        an SSL channel."""
        self._real_connect(address, False)

    def connect_ex(self, address: Any, /) -> int:
        """Connects to remote ADDR, and then wraps the connection in
        an SSL channel."""
        return self._real_connect(address, True)

    def accept(self) -> tuple[socket, Any]:
        """Accepts a new connection from a remote client, and returns
        a tuple containing that new connection wrapped with a server-side
        SSL channel, and the address of the remote client."""
        newsock, addr = super().accept()
        return self._context.wrap_socket(newsock, True, self.do_handshake_on_connect, self.suppress_ragged_eofs), addr

    def get_channel_binding(self, cb_type: str = "tls-unique") -> Any:
        """Get channel binding data for current connection.  Raise ValueError
        if the requested `cb_type` is not supported.  Return bytes of the data
        or None if the data is not available (e.g. before the handshake).
        """
        if cb_type not in CHANNEL_BINDING_TYPES:
            raise ValueError("{0} channel binding type not implemented".format(cb_type))
        if self._snk_tls is None:
            return None
        return _data(_binding(self._snk_tls)) or None


_NOT_CONNECTED = (107, 57, 10057)   # ENOTCONN on Linux, on macOS and the BSDs, on Windows

# -- functions --------------------------------------------------------------------------------------


def RAND_bytes(n: int, /) -> bytes:
    """Generate n cryptographically strong pseudo-random bytes."""
    if n < 0:
        raise ValueError("num must be positive")
    return _data(_good(_random(n)))


def RAND_status() -> bool:
    """Returns True if the OpenSSL PRNG has been seeded with enough data and False if not.

    It is necessary to seed the PRNG with RAND_add() on some platforms before
    using the ssl() function."""
    return _random_ready()


def RAND_add(string: Any, entropy: float, /) -> None:
    """Mix string into the OpenSSL PRNG state.

    entropy (a float) is a lower bound on the entropy contained in
    string.  See RFC 4086."""
    _add_random(string.encode() if isinstance(string, str) else bytes(string), float(entropy))


_MONTHS = ("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")


def cert_time_to_seconds(cert_time: str) -> int:
    """Return the time in seconds since the Epoch, given the timestring
    representing the "notBefore" or "notAfter" date from a certificate
    in ``"%b %d %H:%M:%S %Y %Z"`` strptime format (C locale).

    "notBefore" or "notAfter" dates must use UTC (RFC 5280).

    Month is one of: Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec
    UTC should be specified as GMT (see ASN1_TIME_print())
    """
    import datetime

    words = cert_time[3:].split()
    clock = words[1].split(":") if len(words) == 4 else []
    if cert_time[:3].title() in _MONTHS and len(clock) == 3 and words[3].upper() == "GMT" and all([w.isdigit() for w in [words[0], words[2], *clock]]):
        month = _MONTHS.index(cert_time[:3].title()) + 1
        try:
            day = datetime.date(int(words[2]), month, int(words[0])).toordinal() - 719163
        except ValueError:
            day = -1
        hour, minute, second = int(clock[0]), int(clock[1]), int(clock[2])
        if day != -1 and hour < 24 and minute < 60 and second < 62:
            return day * 86400 + hour * 3600 + minute * 60 + second
    if cert_time[:3].title() in _MONTHS:
        raise ValueError("time data %r does not match format ' %%d %%H:%%M:%%S %%Y GMT'" % cert_time[3:])
    raise ValueError('time data %r does not match format "%%b %%d %%H:%%M:%%S %%Y GMT"' % cert_time)


PEM_HEADER: str = "-----BEGIN CERTIFICATE-----"
PEM_FOOTER: str = "-----END CERTIFICATE-----"


def DER_cert_to_PEM_cert(der_cert_bytes: bytes) -> str:
    """Takes a certificate in binary DER format and returns the
    PEM version of it as a string."""
    f = base64.b64encode(der_cert_bytes).decode("ascii")
    ss = [PEM_HEADER]
    for i in range(0, len(f), 64):
        ss.append(f[i : i + 64])
    ss.append(PEM_FOOTER + "\n")
    return "\n".join(ss)


def PEM_cert_to_DER_cert(pem_cert_string: str) -> bytes:
    """Takes a certificate in ASCII PEM format and returns the
    DER-encoded version of it as a byte sequence"""
    if not pem_cert_string.startswith(PEM_HEADER):
        raise ValueError("Invalid PEM encoding; must start with %s" % PEM_HEADER)
    if not pem_cert_string.strip().endswith(PEM_FOOTER):
        raise ValueError("Invalid PEM encoding; must end with %s" % PEM_FOOTER)
    d = pem_cert_string.strip()[len(PEM_HEADER) : -len(PEM_FOOTER)]
    return base64.b64decode("".join(d.split()).encode("ascii"))


def get_server_certificate(addr: Any, ssl_version: Any = 16, ca_certs: Any = None, timeout: Any = _GLOBAL_DEFAULT_TIMEOUT) -> str:
    """Retrieve the certificate from the server at the specified address,
    and return it as a PEM-encoded string.
    If 'ca_certs' is specified, validate the server cert against it.
    If 'ssl_version' is specified, use it in the connection attempt.
    If 'timeout' is specified, use it in the connection attempt.
    """
    host, port = addr
    context = _create_stdlib_context(ssl_version, cert_reqs=0 if ca_certs is None else 2, cafile=ca_certs)
    with create_connection(addr, timeout=timeout) as sock:
        with context.wrap_socket(sock, server_hostname=host) as sslsock:
            dercert = sslsock.getpeercert(True)
    return DER_cert_to_PEM_cert(dercert)


def get_protocol_name(protocol_code: int) -> str:
    names = {2: "PROTOCOL_TLS", 3: "PROTOCOL_TLSv1", 4: "PROTOCOL_TLSv1_1", 5: "PROTOCOL_TLSv1_2", 16: "PROTOCOL_TLS_CLIENT", 17: "PROTOCOL_TLS_SERVER"}
    return names.get(protocol_code, "<unknown>")
