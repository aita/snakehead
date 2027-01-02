# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""HTTPSConnection of http.client, and the servers of http.server over TLS: apart from those modules, so that only a program that names one of them
is linked with OpenSSL (Syntax.Network_names). Not a module of CPython's.

The class is CPython 3.14's Lib/http/client.py. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF
License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: type annotations.
"""

import socket
import socketserver
import socketserver
import socketserver
import socketserver
import socketserver
import socketserver
import socketserver
import socketserver
import ssl
from http.client import HTTPConnection
from http.server import HTTPServer
from http.server import HTTPServer
from http.server import HTTPServer
from http.server import HTTPServer
from http.server import HTTPServer
from http.server import HTTPServer
from http.server import HTTPServer
from http.server import HTTPServer
from typing import Any

__all__ = ["HTTPSConnection", "HTTPSServer", "ThreadingHTTPSServer"]


def _create_https_context(http_version):
    # Function also used by urllib.request to be able to set the check_hostname
    # attribute on a context object.
    context = ssl._create_default_https_context()
    # send ALPN extension to indicate HTTP/1.1 protocol
    if http_version == 11:
        context.set_alpn_protocols(['http/1.1'])
    # enable PHA for TLS 1.3 connections if available
    if context.post_handshake_auth is not None:
        context.post_handshake_auth = True
    return context


class HTTPSConnection(HTTPConnection):
    "This class allows communication via SSL."

    default_port = 443

    def __init__(self, host: str, port: int | None = None, *, timeout: Any = socket._GLOBAL_DEFAULT_TIMEOUT,
                 source_address: Any = None, context: Any = None, blocksize: int = 8192) -> None:
        super().__init__(host, port, timeout, source_address, blocksize)
        if context is None:
            context = _create_https_context(self._http_vsn)
        self._context: Any = context

    def connect(self) -> None:
        "Connect to a host on a given (SSL) port."
        super().connect()
        self.sock = self._context.wrap_socket(self.sock, server_hostname=self._tunnel_host or self.host)


class HTTPSServer(HTTPServer):
    def __init__(self, server_address: Any, RequestHandlerClass: Any, bind_and_activate: bool = True, *, certfile: Any, keyfile: Any = None,
                 password: Any = None, alpn_protocols: Any = None) -> None:
        self.certfile: Any = certfile
        self.keyfile: Any = keyfile
        self.password: Any = password
        # Support by default HTTP/1.1
        self.alpn_protocols: Any = ["http/1.1"] if alpn_protocols is None else alpn_protocols
        super().__init__(server_address, RequestHandlerClass, bind_and_activate)

    def server_activate(self) -> None:
        """Wrap the socket in SSLSocket."""
        super().server_activate()
        context = self._create_context()
        self.socket = context.wrap_socket(self.socket, server_side=True)

    def _create_context(self):
        """Create a secure SSL context."""
        context = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
        context.load_cert_chain(self.certfile, self.keyfile, self.password)
        context.set_alpn_protocols(self.alpn_protocols)
        return context


class ThreadingHTTPSServer(HTTPSServer):
    # Decides how threads will act upon termination of the
    # main process
    daemon_threads = True
    # If true, server_close() waits until all non-daemonic threads terminate.
    block_on_close = True

    def process_request_thread(self, request: Any, client_address: Any) -> None:
        """Same as in BaseServer but as a thread.

        In addition, exception handling is done here.
        """
        socketserver._snk_thread(self, request, client_address)

    def process_request(self, request: Any, client_address: Any) -> None:
        """Start a new thread to process the request."""
        socketserver._snk_start(self, request, client_address)

    def server_close(self) -> None:
        super().server_close()
        socketserver._snk_join(self)
