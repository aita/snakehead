# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""An extensible library for opening URLs using a variety of protocols

The simplest way to use this module is to call the urlopen function,
which accepts a string containing a URL or a Request object (described
below).  It opens the URL and returns the results as file-like
object; the returned object has some extra methods described below.

The OpenerDirector manages a collection of Handler objects that do
all the actual work.  Each Handler implements a particular protocol or
option.  The OpenerDirector is a composite object that invokes the
Handlers needed to open the requested URL.  For example, the
HTTPHandler performs HTTP GET and POST requests and deals with
non-error returns.  The HTTPRedirectHandler automatically deals with
HTTP 301, 302, 303, 307, and 308 redirect errors, and the
HTTPBasicAuthHandler deals with basic authentication.

urlopen(url, data=None) -- Basic usage is the same as original
urllib.  pass the url and optionally data to post to an HTTP URL, and
get a file-like object back.  One difference is that you can also pass
a Request instance instead of URL.  Raises a URLError (subclass of
OSError); for HTTP errors, raises an HTTPError, which can also be
treated as a valid response.

build_opener -- Function that creates a new OpenerDirector instance.
Will install the default handlers.  Accepts one or more Handlers as
arguments, either instances or Handler classes that it will
instantiate.  If one of the argument is a subclass of the default
handler, the argument will be installed instead of the default.

install_opener -- Installs a new opener as the default opener.

Snakehead: what a client of HTTP and HTTPS needs, with data: and file: URLs. Not there: FTP, cookies (HTTPCookieProcessor), digest authentication,
and the proxies of macOS' and Windows' settings (those of the environment are taken). A program that imports this module is linked with
OpenSSL, for https URLs (docs/design/socket.md).

The classes are those of CPython 3.14's Lib/urllib/request.py. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF
License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: type annotations; no audit events; the
methods that CPython makes by assignment written out; regular expressions as loops.
"""

import base64
import io
import mimetypes
import os
import socket
import sys
import tempfile
from typing import Any
from urllib.error import ContentTooShortError, HTTPError, URLError
from urllib.parse import quote, unquote, unquote_to_bytes, urljoin, urlparse, urlsplit
from urllib.response import addinfourl

import http.client
from _http_message import formatdate, parse
from _http_tls import HTTPSConnection

__all__ = [
    # Classes
    "Request", "OpenerDirector", "BaseHandler", "HTTPDefaultErrorHandler",
    "HTTPRedirectHandler", "ProxyHandler",
    "HTTPPasswordMgr", "HTTPPasswordMgrWithDefaultRealm",
    "HTTPPasswordMgrWithPriorAuth", "AbstractBasicAuthHandler",
    "HTTPBasicAuthHandler", "ProxyBasicAuthHandler",
    "AbstractHTTPHandler", "HTTPHandler", "HTTPSHandler", "FileHandler", "DataHandler",
    "UnknownHandler", "HTTPErrorProcessor",
    # Functions
    "urlopen", "install_opener", "build_opener",
    "pathname2url", "url2pathname", "getproxies", "getproxies_environment", "proxy_bypass", "proxy_bypass_environment",
    "parse_http_list", "parse_keqv_list", "request_host",
    # Legacy interface
    "urlretrieve", "urlcleanup",
    "HTTPError", "URLError", "ContentTooShortError",
]


_opener: Any = None


def urlopen(url: Any, data: Any = None, timeout: Any = socket._GLOBAL_DEFAULT_TIMEOUT, *, context: Any = None) -> Any:
    """Open the URL url, which can be either a string or a Request object.

    *data* must be an object specifying additional data to be sent to
    the server, or None if no such data is needed.  See Request for
    details.

    urllib.request module uses HTTP/1.1 and includes a "Connection:close"
    header in its HTTP requests.

    The optional *timeout* parameter specifies a timeout in seconds for
    blocking operations like the connection attempt (if not specified, the
    global default timeout setting will be used).

    If *context* is specified, it must be a ssl.SSLContext instance describing
    the various SSL options. See HTTPSConnection for more details.

    This function always returns an object which can work as a
    context manager and has the properties url, headers, and status.
    See urllib.response.addinfourl for more detail on these properties.

    For HTTP and HTTPS URLs, this function returns a http.client.HTTPResponse
    object slightly modified. In addition to the three new methods above, the
    msg attribute contains the same information as the reason attribute ---
    the reason phrase returned by the server --- instead of the response
    headers as it is specified in the documentation for HTTPResponse.

    In addition, if proxy settings are detected (for example, when a *_proxy
    environment variable like http_proxy is set), ProxyHandler is default
    installed and makes sure the requests are handled through the proxy.
    """
    global _opener
    if context:
        opener = build_opener(HTTPSHandler(None, context))
    elif _opener is None:
        opener = build_opener()
        _opener = opener
    else:
        opener = _opener
    return opener.open(url, data, timeout)


def install_opener(opener: Any) -> None:
    global _opener
    _opener = opener


_url_tempfiles: Any = []


def urlretrieve(url: str, filename: Any = None, reporthook: Any = None, data: Any = None) -> tuple[str, Any]:
    """
    Retrieve a URL into a temporary location on disk.

    Requires a URL argument. If a filename is passed, it is used as
    the temporary file location. The reporthook argument should be
    a callable that accepts a block number, a read size, and the
    total file size of the URL target. The data argument should be
    valid URL encoded data.

    If a filename is passed and the URL points to a local resource,
    the result is a copy from local file to new file.

    Returns a tuple containing the path to the newly created
    data file as well as the resulting HTTPMessage object.
    """
    url_type, path = _splittype(url)
    fp = urlopen(url, data)
    try:
        headers = fp.info()
        # Just return the local path and the "headers" for file://
        # URLs. No sense in performing a copy unless requested.
        if url_type == "file" and not filename:
            return os.path.normpath(path), headers
        # Handle temporary file setup.
        if not filename:
            fd, filename = tempfile.mkstemp()
            os.close(fd)
            _url_tempfiles.append(filename)
        name = os.fspath(filename)
        bs = 1024 * 8
        size = -1
        read = 0
        blocknum = 0
        if "content-length" in headers:
            size = int(headers["Content-Length"])
        if reporthook:
            reporthook(blocknum, bs, size)
        with open(name, "wb") as tfp:
            while True:
                block = fp.read(bs)
                if not block:
                    break
                read += len(block)
                tfp.write(block)
                blocknum += 1
                if reporthook:
                    reporthook(blocknum, bs, size)
    finally:
        fp.close()
    if size >= 0 and read < size:
        raise ContentTooShortError("retrieval incomplete: got only %i out of %i bytes" % (read, size), (name, headers))
    return name, headers


def urlcleanup() -> None:
    """Clean up temporary files from urlretrieve calls."""
    global _opener, _url_tempfiles
    for temp_file in _url_tempfiles:
        try:
            os.unlink(temp_file)
        except OSError:
            pass
    _url_tempfiles = []
    _opener = None


# -- the parts of a URL (CPython's Lib/urllib/parse.py has these private too) ----------------


def _splittype(url):
    """splittype('type:opaquestring') --> 'type', 'opaquestring'."""
    i = url.find(":")
    if i > 0 and "/" not in url[:i]:
        return url[:i].lower(), url[i + 1 :]
    return None, url


def _splithost(url):
    """splithost('//host[:port]/path') --> 'host[:port]', '/path'."""
    if url[:2] != "//":
        return None, url
    end = len(url)
    for c in "/#?":
        i = url.find(c, 2)
        if 0 <= i < end:
            end = i
    path = url[end:]
    if path and path[0] != "/":
        path = "/" + path
    return url[2:end], path


def _splituser(host):
    """splituser('user[:passwd]@host[:port]') --> 'user[:passwd]', 'host[:port]'."""
    user, delim, rest = host.rpartition("@")
    return (user if delim else None), rest


def _splitpasswd(user):
    """splitpasswd('user:passwd') -> 'user', 'passwd'."""
    name, delim, passwd = user.partition(":")
    return name, (passwd if delim else None)


def _splitport(host):
    """splitport('host:port') --> 'host', 'port'."""
    i = host.rfind(":")
    if i >= 0 and (host[i + 1 :] == "" or host[i + 1 :].isdigit()):
        return host[:i], host[i + 1 :] or None
    return host, None


def _unwrapped(url):
    """Transform a string like '<URL:scheme://host/path>' into 'scheme://host/path'."""
    url = str(url).strip()
    if url[:1] == "<" and url[-1:] == ">":
        url = url[1:-1].strip()
    if url[:4] == "URL:":
        url = url[4:].strip()
    return url


def request_host(request: Any) -> str:
    """Return request-host, as defined by RFC 2965.

    Variation from RFC: returned value is lowercased, for convenient
    comparison.
    """
    host = urlparse(str(request.full_url)).netloc
    if host == "":
        host = request.get_header("Host", "")
    # remove port, if present
    name, port = _splitport(host)
    return name.lower() if port is not None else host.lower()


class Request:
    def __init__(self, url: str, data: Any = None, headers: Any = None, origin_req_host: Any = None, unverifiable: bool = False,
                 method: Any = None) -> None:
        self._full_url: Any = None
        self.fragment: Any = None
        self.type: Any = None
        self.host: Any = None
        self.selector: Any = ""
        self.timeout: Any = None
        self.method: Any = method
        self.headers: Any = {}
        self.unredirected_hdrs: Any = {}
        self._data: Any = None
        self._tunnel_host: Any = None
        self.redirect_dict: Any = None
        self._snk_set_url(url)
        self._data = data
        for key, value in (headers or {}).items():
            self.add_header(key, value)
        if origin_req_host is None:
            origin_req_host = request_host(self)
        self.origin_req_host: Any = origin_req_host
        self.unverifiable: bool = unverifiable

    @property
    def full_url(self) -> str:
        if self.fragment:
            return "{}#{}".format(self._full_url, self.fragment)
        return self._full_url

    @full_url.setter
    def full_url(self, url: str) -> None:
        self._snk_set_url(url)

    def _snk_set_url(self, url):
        # unwrap('<URL:type://host/path>') --> 'type://host/path'
        text = _unwrapped(url)
        path, delim, tag = text.rpartition("#")
        self._full_url = path if delim else text
        self.fragment = tag if delim else None
        self._parse()

    @property
    def data(self) -> Any:
        return self._data

    @data.setter
    def data(self, data: Any) -> None:
        if data != self._data:
            self._data = data
            # issue 16464
            # if we change data we need to remove content-length header
            # (cause it's most probably calculated for previous value)
            if self.has_header("Content-length"):
                self.remove_header("Content-length")

    def _parse(self):
        self.type, rest = _splittype(self._full_url)
        if self.type is None:
            raise ValueError("unknown url type: %r" % self.full_url)
        self.host, self.selector = _splithost(rest)
        if self.host:
            self.host = unquote(self.host)

    def get_method(self) -> str:
        """Return a string indicating the HTTP request method."""
        if self.method:
            return self.method
        return "POST" if self.data is not None else "GET"

    def get_full_url(self) -> str:
        return self.full_url

    def set_proxy(self, host: str, type: str) -> None:
        if self.type == "https" and not self._tunnel_host:
            self._tunnel_host = self.host
        else:
            self.type = type
            self.selector = self.full_url
        self.host = host

    def has_proxy(self) -> bool:
        return self.selector == self.full_url

    def add_header(self, key: str, val: Any) -> None:
        # useful for something like authentication
        self.headers[key.capitalize()] = val

    def add_unredirected_header(self, key: str, val: Any) -> None:
        # will not be added to a redirected request
        self.unredirected_hdrs[key.capitalize()] = val

    def has_header(self, header_name: str) -> bool:
        return header_name in self.headers or header_name in self.unredirected_hdrs

    def get_header(self, header_name: str, default: Any = None) -> Any:
        return self.headers.get(header_name, self.unredirected_hdrs.get(header_name, default))

    def remove_header(self, header_name: str) -> None:
        self.headers.pop(header_name, None)
        self.unredirected_hdrs.pop(header_name, None)

    def header_items(self) -> list[Any]:
        hdrs = dict(self.unredirected_hdrs)
        hdrs.update(self.headers)
        return list(hdrs.items())


class OpenerDirector:
    def __init__(self) -> None:
        self.addheaders: Any = [("User-agent", "Python-urllib/3.14")]
        # the handlers in their order: the one that is asked is found by its method's name, http_open, http_error_404 ...
        self.handlers: Any = []

    def add_handler(self, handler: Any) -> None:
        if not hasattr(handler, "add_parent"):
            raise TypeError("expected BaseHandler instance, got %r" % type(handler))
        self.handlers = _with(self.handlers, handler)
        handler.add_parent(self)

    def close(self) -> None:
        # Only exists for backwards compatibility.
        pass

    def _call_chain(self, meth_name, args):
        # Handlers raise an exception if no one else should try to handle
        # the request, or return None if they can't but another handler
        # could.  Otherwise, they return the response.
        for handler in self.handlers:
            if hasattr(handler, meth_name):
                func = getattr(handler, meth_name)
                result = func(*args)
                if result is not None:
                    return result
        return None

    def open(self, fullurl: Any, data: Any = None, timeout: Any = socket._GLOBAL_DEFAULT_TIMEOUT) -> Any:
        # accept a URL or a Request object
        if isinstance(fullurl, str):
            req = Request(fullurl, data)
        else:
            req = fullurl
            if data is not None:
                req.data = data
        req.timeout = timeout
        protocol = req.type
        # pre-process request
        for processor in self.handlers:
            if hasattr(processor, protocol + "_request"):
                meth = getattr(processor, protocol + "_request")
                req = meth(req)
        response = self._open(req)
        # post-process response
        for processor in self.handlers:
            if hasattr(processor, protocol + "_response"):
                meth = getattr(processor, protocol + "_response")
                response = meth(req, response)
        return response

    def _open(self, req):
        for name in ("default_open", req.type + "_open", "unknown_open"):
            result = self._call_chain(name, [req])
            if result:
                return result
        return None

    def error(self, proto: str, *args: Any) -> Any:
        if proto in ("http", "https"):
            # https is not different than http
            result = self._call_chain("http_error_%s" % args[2], args)
            if result:
                return result
            return self._call_chain("http_error_default", args)
        return self._call_chain(proto + "_error", args)


def _with(handlers, handler):
    """The handlers with one more, after those of its order (bisect.insort())."""
    out = []
    put = False
    for h in handlers:
        if not put and handler < h:
            out.append(handler)
            put = True
        out.append(h)
    if not put:
        out.append(handler)
    return out


# XXX probably also want an abstract factory that knows when it makes
# sense to skip a superclass in favor of a subclass and when it might
# make sense to include both


def build_opener(*handlers: Any) -> OpenerDirector:
    """Create an opener object from a list of handlers.

    The opener will use several default handlers, including support
    for HTTP, FTP and when applicable HTTPS.

    If any of the handlers passed as arguments are subclasses of the
    default handlers, the default handlers will not be used.
    """
    opener = OpenerDirector()
    given = [h() if isinstance(h, type) else h for h in handlers]
    for klass in (ProxyHandler, UnknownHandler, HTTPHandler, HTTPDefaultErrorHandler, HTTPRedirectHandler, FileHandler, HTTPErrorProcessor,
                  DataHandler, HTTPSHandler):
        skip = False
        for h in given:
            if isinstance(h, klass):
                skip = True
        if not skip:
            opener.add_handler(klass())
    for h in given:
        opener.add_handler(h)
    return opener


class BaseHandler:
    handler_order = 500
    parent = None

    def add_parent(self, parent: Any) -> None:
        self.parent = parent

    def close(self) -> None:
        # Only exists for backwards compatibility
        pass

    def __lt__(self, other: Any) -> bool:
        if not hasattr(other, "handler_order"):
            # Try to preserve the old behavior of having custom classes
            # inserted after default ones (works only for custom user
            # classes which are not aware of handler_order).
            return True
        return self.handler_order < other.handler_order


class HTTPErrorProcessor(BaseHandler):
    """Process HTTP error responses."""

    handler_order = 1000  # after all other processing

    def http_response(self, request, response):
        code, msg, hdrs = response.code, response.msg, response.info()
        # According to RFC 2616, "2xx" code indicates that the client's
        # request was successfully received, understood, and accepted.
        if not (200 <= code < 300):
            response = self.parent.error("http", request, response, code, msg, hdrs)
        return response

    def https_response(self, request, response):
        return self.http_response(request, response)


class HTTPDefaultErrorHandler(BaseHandler):
    def http_error_default(self, req, fp, code, msg, hdrs):
        raise HTTPError(req.full_url, code, msg, hdrs, fp)


class HTTPRedirectHandler(BaseHandler):
    # maximum number of redirections to any single URL
    # this is needed because of the state that cookies introduce
    max_repeats = 4
    # maximum total number of redirections (regardless of URL) before
    # assuming we're in a loop
    max_redirections = 10

    inf_msg = ("The HTTP server returned a redirect error that would "
               "lead to an infinite loop.\n"
               "The last 30x error message was:\n")

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        """Return a Request or None in response to a redirect.

        This is called by the http_error_30x methods when a
        redirection response is received.  If a redirection should
        take place, return a new Request to allow http_error_30x to
        perform the redirect.  Otherwise, raise HTTPError if no-one
        else should try to handle this url.  Return None if you can't
        but another Handler might.
        """
        m = req.get_method()
        if not ((code in (301, 302, 303, 307, 308) and m in ("GET", "HEAD")) or (code in (301, 302, 303) and m == "POST")):
            raise HTTPError(req.full_url, code, msg, headers, fp)

        # Strictly (according to RFC 2616), 301 or 302 in response to
        # a POST MUST NOT cause a redirection without confirmation
        # from the user (of urllib.request, in this case).  In practice,
        # essentially all clients do redirect in this case, so we do
        # the same.

        # Be conciliant with URIs containing a space.  This is mainly
        # redundant with the more complete encoding done in http_error_302(),
        # but it is kept for compatibility with other callers.
        newurl = newurl.replace(" ", "%20")

        newheaders = {}
        for k, v in req.headers.items():
            if k.lower() not in ("content-length", "content-type"):
                newheaders[k] = v
        return Request(newurl, None, newheaders, req.origin_req_host, True, "HEAD" if m == "HEAD" else "GET")

    # Implementation note: To avoid the server sending us into an
    # infinite loop, the request object needs to track what URLs we
    # have already seen.  Do this by adding a handler-specific
    # attribute to the Request object.
    def http_error_302(self, req, fp, code, msg, headers):
        # Some servers (incorrectly) return multiple Location headers
        # (so probably same goes for URI).  Use first header.
        if "location" in headers:
            newurl = headers["location"]
        elif "uri" in headers:
            newurl = headers["uri"]
        else:
            return None

        # fix a possible malformed URL
        parts = urlparse(str(newurl))

        # For security reasons we don't allow redirection to anything other
        # than http, https or ftp.
        if parts.scheme not in ("http", "https", "ftp", ""):
            raise HTTPError(newurl, code, "%s - Redirection to url '%s' is not allowed" % (msg, newurl), headers, fp)

        if not parts.path and parts.netloc:
            end = newurl.index(parts.netloc) + len(parts.netloc)
            newurl = newurl[:end] + "/" + newurl[end:]

        # http.client.parse_headers() decodes as ISO-8859-1.  Recover the
        # original bytes and percent-encode non-ASCII bytes, and any special
        # characters such as the space.
        newurl = quote(str(newurl), "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~", "iso-8859-1")
        newurl = urljoin(str(req.full_url), newurl)

        # XXX Probably want to forget about the state of the current
        # request, although that might interact poorly with other
        # handlers that also use handler-specific request attributes
        new = self.redirect_request(req, fp, code, msg, headers, newurl)
        if new is None:
            return None

        # loop detection
        # .redirect_dict has a key url if url was previously visited.
        if req.redirect_dict is not None:
            visited = req.redirect_dict
            new.redirect_dict = visited
            if visited.get(newurl, 0) >= self.max_repeats or len(visited) >= self.max_redirections:
                raise HTTPError(req.full_url, code, self.inf_msg + msg, headers, fp)
        else:
            visited = {}
            req.redirect_dict = visited
            new.redirect_dict = visited
        visited[newurl] = visited.get(newurl, 0) + 1

        # Don't close the fp until we are sure that we won't use it
        # with HTTPError.
        fp.read()
        fp.close()

        return self.parent.open(new, None, req.timeout)

    def http_error_301(self, req, fp, code, msg, headers):
        return self.http_error_302(req, fp, code, msg, headers)

    def http_error_303(self, req, fp, code, msg, headers):
        return self.http_error_302(req, fp, code, msg, headers)

    def http_error_307(self, req, fp, code, msg, headers):
        return self.http_error_302(req, fp, code, msg, headers)

    def http_error_308(self, req, fp, code, msg, headers):
        return self.http_error_302(req, fp, code, msg, headers)


# -- proxies ----------------------------------------------------------------------------------


def _parse_proxy(proxy):
    """Return (scheme, user, password, host/port) given a URL or an authority.

    If a URL is supplied, it must have an authority (host:port) component.
    According to RFC 3986, having an authority component means the URL must
    have two slashes after the scheme.
    """
    scheme, r_scheme = _splittype(proxy)
    if not r_scheme.startswith("/"):
        # authority
        scheme = None
        authority = proxy
    else:
        # URL
        if not r_scheme.startswith("//"):
            raise ValueError("proxy URL with no authority: %r" % proxy)
        # We have an authority, so for RFC 3986-compliant URLs (by ss 3.
        # and 3.3.), path is empty or starts with '/'
        end = r_scheme.find("/", r_scheme.find("@") if "@" in r_scheme else 2)
        authority = r_scheme[2:] if end == -1 else r_scheme[2:end]
    userinfo, hostport = _splituser(authority)
    user = password = None
    if userinfo is not None:
        user, password = _splitpasswd(userinfo)
    return scheme, user, password, hostport


class ProxyHandler(BaseHandler):
    # Proxies must be in front
    handler_order = 100

    def __init__(self, proxies: Any = None) -> None:
        if proxies is None:
            proxies = getproxies()
        self.proxies: Any = {}
        for kind, url in proxies.items():
            self.proxies[kind.lower()] = url

    def http_open(self, req):
        return self.proxy_open(req, self.proxies["http"], "http") if "http" in self.proxies else None

    def https_open(self, req):
        return self.proxy_open(req, self.proxies["https"], "https") if "https" in self.proxies else None

    def proxy_open(self, req, proxy, type):
        orig_type = req.type
        proxy_type, user, password, hostport = _parse_proxy(proxy)
        if proxy_type is None:
            proxy_type = orig_type

        if req.host and proxy_bypass(req.host):
            return None

        if user and password:
            user_pass = "%s:%s" % (unquote(user), unquote(password))
            creds = base64.b64encode(user_pass.encode()).decode("ascii")
            req.add_header("Proxy-authorization", "Basic " + creds)
        req.set_proxy(unquote(hostport), proxy_type)
        if orig_type == proxy_type or orig_type == "https":
            # let other handlers take care of it
            return None
        # need to start over, because the other handlers don't
        # grok the proxy's URL type
        return self.parent.open(req, None, req.timeout)


def getproxies_environment() -> dict[str, Any]:
    """Return a dictionary of scheme -> proxy server URL mappings.

    Scan the environment for variables named <scheme>_proxy;
    this seems to be the standard convention.
    """
    # in order to prefer lowercase variables, process environment in
    # two passes: first matches any, second pass matches lowercase only
    proxies = {}
    environment = []
    for name in os.environ:
        # fast screen underscore position before more expensive case-folding
        if len(name) > 5 and name[-6] == "_" and name[-5:].lower() == "proxy":
            environment.append((name, os.environ[name], name[:-6].lower()))
    for name, value, proxy_name in environment:
        if value:
            proxies[proxy_name] = value
    # CVE-2016-1000110 - If we are running as CGI script, forget HTTP_PROXY
    # (non-all-lowercase) as it may be set from the web server by a "Proxy:"
    # header from the client
    # If "proxy" is lowercase, it will still be used thanks to the next block
    if "REQUEST_METHOD" in os.environ:
        proxies.pop("http", None)
    for name, value, proxy_name in environment:
        if name[-6:] == "_proxy":
            if value:
                proxies[proxy_name] = value
            else:
                proxies.pop(proxy_name, None)
    return proxies


def getproxies() -> dict[str, Any]:
    return getproxies_environment()


def proxy_bypass_environment(host: str, proxies: Any = None) -> bool:
    """Test if proxies should not be used for a particular host.

    Checks the proxy dict for the value of no_proxy, which should
    be a list of comma separated DNS suffixes, or '*' for all hosts.

    """
    if proxies is None:
        proxies = getproxies_environment()
    # don't bypass, if no_proxy isn't specified
    no_proxy = proxies.get("no")
    if no_proxy is None:
        return False
    # '*' is special case for always bypass
    if no_proxy == "*":
        return True
    host = host.lower()
    # strip port off host
    hostonly = _splitport(host)[0]
    # check if the host ends with any of the DNS suffixes
    for name in no_proxy.split(","):
        name = name.strip()
        if name:
            name = name.lstrip(".")  # ignore leading dots
            name = name.lower()
            if hostonly == name or host == name:
                return True
            name = "." + name
            if hostonly.endswith(name) or host.endswith(name):
                return True
    # otherwise, don't bypass
    return False


def proxy_bypass(host: str) -> bool:
    return proxy_bypass_environment(host)


# -- passwords --------------------------------------------------------------------------------


class HTTPPasswordMgr:
    def __init__(self) -> None:
        self.passwd: Any = {}

    def add_password(self, realm: Any, uri: Any, user: str, passwd: str) -> None:
        # uri could be a single URI or a sequence
        if isinstance(uri, str):
            uri = [uri]
        if realm not in self.passwd:
            self.passwd[realm] = []
        for default_port in (True, False):
            reduced = [self.reduce_uri(u, default_port) for u in uri]
            entries = []
            put = False
            for known, info in self.passwd[realm]:
                if known == reduced:
                    entries.append((reduced, (user, passwd)))
                    put = True
                else:
                    entries.append((known, info))
            if not put:
                entries.append((reduced, (user, passwd)))
            self.passwd[realm] = entries

    def find_user_password(self, realm: Any, authuri: str) -> tuple[Any, Any]:
        for default_port in (True, False):
            reduced_authuri = self.reduce_uri(authuri, default_port)
            for uris, authinfo in self.passwd.get(realm, []):
                for uri in uris:
                    if self.is_suburi(uri, reduced_authuri):
                        return authinfo[0], authinfo[1]
        return None, None

    def reduce_uri(self, uri: str, default_port: bool = True) -> tuple[Any, Any]:
        """Accept authority or URI and extract only the authority and path."""
        # note HTTP URLs do not have a userinfo component
        parts = urlsplit(uri)
        if parts.netloc:
            # URI
            scheme = parts.scheme
            authority = parts.netloc
            path = parts.path or "/"
        else:
            # host or host:port
            scheme = None
            authority = uri
            path = "/"
        host, port = _splitport(authority)
        if default_port and port is None and scheme is not None:
            dport = {"http": 80, "https": 443}.get(scheme)
            if dport is not None:
                authority = "%s:%d" % (host, dport)
        return authority, path

    def is_suburi(self, base: Any, test: Any) -> bool:
        """Check if test is below base in a URI tree

        Both args must be URIs in reduced form.
        """
        if base == test:
            return True
        if base[0] != test[0]:
            return False
        prefix = base[1]
        if prefix[-1:] != "/":
            prefix += "/"
        return test[1].startswith(prefix)


class HTTPPasswordMgrWithDefaultRealm(HTTPPasswordMgr):
    def find_user_password(self, realm: Any, authuri: str) -> tuple[Any, Any]:
        user, password = super().find_user_password(realm, authuri)
        if user is not None:
            return user, password
        return super().find_user_password(None, authuri)


class HTTPPasswordMgrWithPriorAuth(HTTPPasswordMgrWithDefaultRealm):
    def __init__(self) -> None:
        self.authenticated: Any = {}
        super().__init__()

    def add_password(self, realm: Any, uri: Any, user: str, passwd: str, is_authenticated: bool = False) -> None:
        self.update_authenticated(uri, is_authenticated)
        # Add a default for prior auth requests
        if realm is not None:
            super().add_password(None, uri, user, passwd)
        super().add_password(realm, uri, user, passwd)

    def update_authenticated(self, uri: Any, is_authenticated: bool = False) -> None:
        # uri could be a single URI or a sequence
        if isinstance(uri, str):
            uri = [uri]
        for default_port in (True, False):
            for u in uri:
                self.authenticated[self.reduce_uri(u, default_port)] = is_authenticated

    def is_authenticated(self, authuri: str) -> Any:
        for default_port in (True, False):
            reduced_authuri = self.reduce_uri(authuri, default_port)
            for uri in self.authenticated:
                if self.is_suburi(uri, reduced_authuri):
                    return self.authenticated[uri]
        return None


def _challenges(header):
    """The schemes and realms of a WWW-Authenticate header: ("Basic", "the realm"), the realm None where there is none."""
    found = []
    for part in _parts(header):
        words = part.strip(" \t").split(None, 1)
        if len(words) == 2 and "=" not in words[0] and words[1][:6].lower() == "realm=":
            value = words[1][6:]
            if value[:1] in ('"', "'"):
                end = value.find(value[0], 1)
                value = value[1:end] if end >= 0 else None
            if value is not None:
                found.append((words[0], value))
    if not found:
        found.append((header.split()[0] if header.strip() else "", None))
    return found


def _parts(header):
    """The text between the commas that are in no quotes."""
    out = []
    part = ""
    quoted = ""
    for c in header:
        if quoted:
            if c == quoted:
                quoted = ""
        elif c in "\"'":
            quoted = c
        elif c == ",":
            out.append(part)
            part = ""
            continue
        part += c
    out.append(part)
    return out


class AbstractBasicAuthHandler(BaseHandler):
    auth_header = "Authorization"

    # XXX could pre-emptively send auth info already accepted (RFC 2617,
    # end of section 2, and section 1.2 immediately after "credentials"
    # production).

    def __init__(self, password_mgr: Any = None) -> None:
        if password_mgr is None:
            password_mgr = HTTPPasswordMgr()
        self.passwd: Any = password_mgr

    def add_password(self, realm: Any, uri: Any, user: str, passwd: str) -> None:
        self.passwd.add_password(realm, uri, user, passwd)

    def http_error_auth_reqed(self, authreq, host, req, headers):
        # host may be an authority (without userinfo) or a URL with an
        # authority
        found = headers.get_all(authreq)
        if not found:
            # no header found
            return None

        unsupported = None
        for header in found:
            for scheme, realm in _challenges(header):
                if scheme.lower() != "basic":
                    unsupported = scheme
                    continue

                if realm is not None:
                    # Use the first matching Basic challenge.
                    # Ignore following challenges even if they use the Basic
                    # scheme.
                    return self.retry_http_basic_auth(host, req, realm)

        if unsupported is not None:
            raise ValueError("AbstractBasicAuthHandler does not support the following scheme: %r" % (unsupported,))
        return None

    def retry_http_basic_auth(self, host, req, realm):
        user, pw = self.passwd.find_user_password(realm, host)
        if pw is None:
            return None
        raw = "%s:%s" % (user, pw)
        auth = "Basic " + base64.b64encode(raw.encode()).decode("ascii")
        if req.get_header(self.auth_header, None) == auth:
            return None
        req.add_unredirected_header(self.auth_header, auth)
        return self.parent.open(req, None, req.timeout)

    def http_request(self, req):
        if not isinstance(self.passwd, HTTPPasswordMgrWithPriorAuth) or not self.passwd.is_authenticated(req.full_url):
            return req

        if not req.has_header("Authorization"):
            user, passwd = self.passwd.find_user_password(None, req.full_url)
            credentials = "{0}:{1}".format(user, passwd).encode()
            req.add_unredirected_header("Authorization", "Basic " + base64.b64encode(credentials).decode())
        return req

    def http_response(self, req, response):
        if isinstance(self.passwd, HTTPPasswordMgrWithPriorAuth):
            self.passwd.update_authenticated(req.full_url, 200 <= response.code < 300)
        return response

    def https_request(self, req):
        return self.http_request(req)

    def https_response(self, req, response):
        return self.http_response(req, response)


class HTTPBasicAuthHandler(AbstractBasicAuthHandler):
    auth_header = "Authorization"

    def http_error_401(self, req, fp, code, msg, headers):
        return self.http_error_auth_reqed("www-authenticate", req.full_url, req, headers)


class ProxyBasicAuthHandler(AbstractBasicAuthHandler):
    auth_header = "Proxy-authorization"

    def http_error_407(self, req, fp, code, msg, headers):
        # http_error_auth_reqed requires that there is no userinfo component in
        # authority.  Assume there isn't one, since urllib.request does not (and
        # should not, RFC 3986 s. 3.2.1) support requests for URLs containing
        # userinfo.
        return self.http_error_auth_reqed("proxy-authenticate", req.host, req, headers)


# -- HTTP -------------------------------------------------------------------------------------


class AbstractHTTPHandler(BaseHandler):
    def __init__(self, debuglevel: Any = None) -> None:
        self._debuglevel: int = debuglevel if debuglevel is not None else 0

    def set_http_debuglevel(self, level: int) -> None:
        self._debuglevel = level

    def do_request_(self, request):
        host = request.host
        if not host:
            raise URLError("no host given")

        if request.data is not None:  # POST
            data = request.data
            if isinstance(data, str):
                raise TypeError("POST data should be bytes, an iterable of bytes, or a file object. It cannot be of type str.")
            if not request.has_header("Content-type"):
                request.add_unredirected_header("Content-type", "application/x-www-form-urlencoded")
            if not request.has_header("Content-length") and not request.has_header("Transfer-encoding"):
                content_length = http.client.HTTPConnection._get_content_length(data, request.get_method())
                if content_length is not None:
                    request.add_unredirected_header("Content-length", str(content_length))
                else:
                    request.add_unredirected_header("Transfer-encoding", "chunked")

        sel_host = host
        if request.has_proxy():
            sel_host = _splithost(_splittype(request.selector)[1])[0]

        if not request.has_header("Host"):
            request.add_unredirected_header("Host", sel_host)
        for name, value in self.parent.addheaders:
            name = name.capitalize()
            if not request.has_header(name):
                request.add_unredirected_header(name, value)
        return request

    def do_open(self, h, req):
        """Return an HTTPResponse object for the request, over the connection h.
        """
        h.set_debuglevel(self._debuglevel)

        given = dict(req.unredirected_hdrs)
        for k, v in req.headers.items():
            if k not in given:
                given[k] = v

        # TODO(jhylton): Should this be redesigned to handle
        # persistent connections?

        # We want to make an HTTP/1.1 request, but the addinfourl
        # class isn't prepared to deal with a persistent connection.
        # It will try to read all remaining data from the socket,
        # which will block while the server waits for the next request.
        # So make sure the connection gets closed after the (only)
        # request.
        given["Connection"] = "close"
        headers = {}
        for name, val in given.items():
            headers[name.title()] = val

        if req._tunnel_host:
            tunnel_headers = {}
            if "Proxy-Authorization" in headers:
                # Proxy-Authorization should not be sent to origin
                # server.
                tunnel_headers["Proxy-Authorization"] = headers.pop("Proxy-Authorization")
            h.set_tunnel(req._tunnel_host, None, tunnel_headers)

        try:
            try:
                h.request(req.get_method(), req.selector, req.data, headers, encode_chunked=req.has_header("Transfer-encoding"))
            except OSError as err:  # timeout error
                raise URLError(err) from err
            r = h.getresponse()
        except BaseException:
            h.close()
            raise

        # If the server does not send us a 'Connection: close' header,
        # HTTPConnection assumes the socket should be left open. Manually
        # mark the socket to be closed when this response object goes away.
        if h.sock:
            h.sock.close()
            h.sock = None

        r.url = req.get_full_url()
        # This line replaces the .msg attribute of the HTTPResponse
        # with .headers, because urllib clients expect the response to
        # have the reason in .msg.  It would be good to mark this
        # attribute is deprecated and get then to use info() or
        # .headers.
        r.msg = r.reason
        return r


def _host_of(req):
    if not req.host:
        raise URLError("no host given")
    return req.host


class HTTPHandler(AbstractHTTPHandler):
    def http_open(self, req):
        return self.do_open(http.client.HTTPConnection(_host_of(req), timeout=req.timeout), req)

    def http_request(self, request):
        return self.do_request_(request)


class HTTPSHandler(AbstractHTTPHandler):
    def __init__(self, debuglevel: Any = None, context: Any = None, check_hostname: Any = None) -> None:
        super().__init__(debuglevel)
        # (the default one, whose certificates take time to read, is made by the first https URL)
        self._context: Any = context
        if check_hostname is not None and context is not None:
            context.check_hostname = check_hostname

    def https_open(self, req):
        h = HTTPSConnection(_host_of(req), timeout=req.timeout, context=self._context)
        self._context = h._context
        return self.do_open(h, req)

    def https_request(self, request):
        return self.do_request_(request)


class UnknownHandler(BaseHandler):
    def unknown_open(self, req):
        raise URLError("unknown url type: %s" % req.type)


def parse_keqv_list(l: Any) -> dict[str, Any]:
    """Parse list of key=value strings where keys are not duplicated."""
    parsed = {}
    for elt in l:
        k, v = elt.split("=", 1)
        if v[0] == '"' and v[-1] == '"':
            v = v[1:-1]
        parsed[k] = v
    return parsed


def parse_http_list(s: str) -> list[Any]:
    """Parse lists as described by RFC 2068 Section 2.

    In particular, parse comma-separated lists where the elements of
    the list may include quoted-strings.  A quoted-string could
    contain a comma.  A non-quoted string could have quotes in the
    middle.  Neither commas nor quotes count if they are escaped.
    Only double-quotes count, not single-quotes.
    """
    res = []
    part = ""
    escape = False
    quoted = False
    for cur in s:
        if escape:
            part += cur
            escape = False
            continue
        if quoted:
            if cur == "\\":
                escape = True
                continue
            if cur == '"':
                quoted = False
            part += cur
            continue
        if cur == ",":
            res.append(part)
            part = ""
            continue
        if cur == '"':
            quoted = True
        part += cur
    # append last part
    if part:
        res.append(part)
    return [part.strip() for part in res]


# -- files and data ----------------------------------------------------------------------------


class FileHandler(BaseHandler):
    def file_open(self, req):
        # not entirely sure what the rules are here
        path = url2pathname(req.full_url, require_scheme=True)
        try:
            stats = os.stat(path)
            mtype = mimetypes.guess_file_type(path)[0]
            headers = parse(http.client.HTTPMessage(), "Content-type: %s\nContent-length: %d\nLast-modified: %s\n" % (
                mtype or "text/plain", stats.st_size, formatdate(stats.st_mtime, False, True)))
            return addinfourl(open(path, "rb"), headers, pathname2url(path, add_scheme=True))
        except OSError as exp:
            raise URLError(exp) from exp


class DataHandler(BaseHandler):
    def data_open(self, req):
        # data URLs as specified in RFC 2397.
        #
        # ignores POSTed data
        #
        # syntax:
        # dataurl   := "data:" [ mediatype ] [ ";base64" ] "," data
        # mediatype := [ type "/" subtype ] *( ";" parameter )
        # data      := *urlchar
        # parameter := attribute "=" value
        url = req.full_url

        scheme, data = url.split(":", 1)
        mediatype, data = data.split(",", 1)

        # Disallow control characters within mediatype.
        for c in mediatype:
            if c < " " or c == "\x7f":
                raise ValueError("Control characters not allowed in data: mediatype")

        # even base64 encoded data URLs might be quoted so unquote in any case:
        content = unquote_to_bytes(str(data))
        if mediatype.endswith(";base64"):
            content = base64.b64decode(content)
            mediatype = mediatype[:-7]

        if not mediatype:
            mediatype = "text/plain;charset=US-ASCII"

        headers = parse(http.client.HTTPMessage(), "Content-type: %s\nContent-length: %d\n" % (mediatype, len(content)))
        return addinfourl(io.BytesIO(content), headers, url)


# Code moved from the old urllib module


def url2pathname(url: str, *, require_scheme: bool = False, resolve_host: bool = False) -> str:
    """Convert the given file URL to a local file system path.

    The 'file:' scheme prefix must be omitted unless *require_scheme*
    is set to true.

    The URL authority may be resolved with gethostbyname() if
    *resolve_host* is set to true.
    """
    if not require_scheme:
        url = "file:" + url
    parts = urlsplit(url)  # Discard query and fragment.
    authority, path = parts.netloc, parts.path
    if parts.scheme != "file":
        raise URLError("URL is missing a 'file:' scheme")
    if sys.platform == "win32":
        if authority[1:2] == ":":
            # e.g. file://c:/file.txt
            path = authority + path
        elif not _is_local_authority(authority, resolve_host):
            # e.g. file://server/share/file.txt
            path = "//" + authority + path
        elif path[:3] == "///":
            # e.g. file://///server/share/file.txt
            path = path[1:]
        else:
            if path[:1] == "/" and path[2:3] in (":", "|"):
                # Skip past extra slash before DOS drive in URL path.
                path = path[1:]
            if path[1:2] == "|":
                # Older URLs use a pipe after a drive letter
                path = path[:1] + ":" + path[2:]
        path = path.replace("/", "\\")
    elif not _is_local_authority(authority, resolve_host):
        raise URLError("file:// scheme is supported only on localhost")
    return unquote(path)


def pathname2url(pathname: str, *, add_scheme: bool = False) -> str:
    """Convert the given local file system path to a file URL.

    The 'file:' scheme prefix is omitted unless *add_scheme*
    is set to true.
    """
    scheme = "file:" if add_scheme else ""
    if sys.platform == "win32":
        pathname = pathname.replace("\\", "/")
        if pathname[1:2] == ":":
            return scheme + "///" + pathname[:2] + quote(pathname[2:])
        if pathname[:2] == "//":
            # Add explicitly empty authority to avoid interpreting the path
            # as authority.
            return scheme + "//" + quote(pathname)
        return scheme + quote(pathname)
    if pathname[:1] == "/":
        # Add explicitly empty authority to absolute path. If the path
        # starts with exactly one slash then this change is mostly
        # cosmetic, but if it begins with two or more slashes then this
        # avoids interpreting the path as a URL authority.
        scheme += "//"
    return scheme + quote(pathname)


def _is_local_authority(authority, resolve):
    # Compare hostnames
    if not authority or authority == "localhost":
        return True
    try:
        hostname = socket.gethostname()
    except OSError:
        return False
    if authority == hostname:
        return True
    # Compare IP addresses
    if not resolve:
        return False
    try:
        address = socket.gethostbyname(authority)
        return address == "127.0.0.1" or address == socket.gethostbyname(hostname)
    except OSError:
        return False
