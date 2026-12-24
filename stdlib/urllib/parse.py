# SPDX-License-Identifier: MIT AND PSF-2.0
"""Parse (absolute and relative) URLs.

Snakehead: of str. quote(), quote_plus() and unquote_to_bytes() take bytes too, and
quote_from_bytes() and unquote_to_bytes() give and take them; the parsing functions take no
bytes. urlencode() takes a dict whose values are all of one of str, int, float and bool (no
list of pairs, no quote_via; doseq changes nothing for such values). parse_qs() and parse_qsl()
have no max_num_fields=None other than the default's meaning, and take a str.

Lib/urllib/parse.py of CPython 3.14.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; of str; the regular expressions, ipaddress and unicodedata's part
written out; the results as typing.NamedTuple classes.
"""

from typing import Final, NamedTuple

__all__ = ["DefragResult", "ParseResult", "SplitResult", "parse_qs", "parse_qsl", "quote", "quote_from_bytes",
           "quote_plus", "unquote", "unquote_plus", "unquote_to_bytes", "urldefrag", "urlencode", "urljoin",
           "urlparse", "urlsplit", "urlunparse", "urlunsplit"]

# the schemes that understand relative URLs, a netloc, and parameters
_uses_relative: Final = ("", "ftp", "http", "gopher", "nntp", "imap", "wais", "file", "https", "shttp", "mms",
                         "prospero", "rtsp", "rtsps", "rtspu", "sftp", "svn", "svn+ssh", "ws", "wss")
_uses_netloc: Final = ("", "ftp", "http", "gopher", "nntp", "telnet", "imap", "wais", "file", "mms", "https",
                       "shttp", "snews", "prospero", "rtsp", "rtsps", "rtspu", "rsync", "svn", "svn+ssh", "sftp",
                       "nfs", "git", "git+ssh", "ws", "wss", "itms-services")
_uses_params: Final = ("", "ftp", "hdl", "prospero", "http", "imap", "https", "shttp", "rtsp", "rtsps", "rtspu",
                       "sip", "sips", "mms", "sftp", "tel")
_scheme_chars: Final = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789+-."
# Leading and trailing C0 control and space to be stripped per WHATWG spec
_C0_CONTROL_OR_SPACE: Final = ("\x00\x01\x02\x03\x04\x05\x06\x07\x08\t\n\x0b\x0c\r\x0e\x0f\x10\x11\x12\x13\x14"
                               "\x15\x16\x17\x18\x19\x1a\x1b\x1c\x1d\x1e\x1f ")
# the characters whose NFKC form holds one of /?#@: (of which a netloc may hold none)
_NFKC_DELIMITERS: Final = ("\u2047\u2048\u2049\u2100\u2101\u2105\u2106\u2a74\ufe13\ufe16\ufe55\ufe56\ufe5f\ufe6b"
                           "\uff03\uff0f\uff1a\uff1f\uff20")
_ALWAYS_SAFE: Final = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-~"
_HEX: Final = "0123456789ABCDEF"


# ---- the codecs, an error handler named by a variable

def _encode(s: str, encoding: str, errors: str) -> bytes:
    if errors == "strict":
        return s.encode(encoding)
    if errors == "replace":
        return s.encode(encoding, "replace")
    if errors == "ignore":
        return s.encode(encoding, "ignore")
    if errors == "backslashreplace":
        return s.encode(encoding, "backslashreplace")
    if errors == "surrogatepass":
        return s.encode(encoding, "surrogatepass")
    raise LookupError(f"unknown error handler name '{errors}'")


def _decode(data: bytes, encoding: str, errors: str) -> str:
    if errors == "replace":
        return data.decode(encoding, "replace")
    if errors == "strict":
        return data.decode(encoding)
    if errors == "ignore":
        return data.decode(encoding, "ignore")
    if errors == "backslashreplace":
        return data.decode(encoding, "backslashreplace")
    if errors == "surrogatepass":
        return data.decode(encoding, "surrogatepass")
    raise LookupError(f"unknown error handler name '{errors}'")


# ---- quoting

def quote_from_bytes(bs: bytes, safe: str = "/") -> str:
    """Like quote(), but accepts a bytes object rather than a str, and does
    not perform string-to-bytes encoding.  It always returns an ASCII string.
    """
    if not bs:
        return ""
    out: list[str] = []
    for i in range(len(bs)):
        b = bs[i]
        c = chr(b)
        if b < 128 and (c in _ALWAYS_SAFE or c in safe):
            out.append(c)
        else:
            out.append("%" + _HEX[b >> 4] + _HEX[b & 15])
    return "".join(out)


def quote(string: str | bytes, safe: str = "/", encoding: str | None = None, errors: str | None = None) -> str:
    """quote('abc def') -> 'abc%20def'

    Each part of a URL, e.g. the path info, the query, etc., has a
    different set of reserved characters that must be quoted. The
    quote function offers a cautious (not minimal) way to quote a
    string for most of these parts.

    By default, the quote function is intended for quoting the path
    section of a URL.  Thus, it will not encode '/'.  This character
    is reserved, but in typical usage the quote function is being
    called on a path where the existing slash characters are to be
    preserved.
    """
    if isinstance(string, str):
        if not string:
            return string
        data = _encode(string, "utf-8" if encoding is None else encoding, "strict" if errors is None else errors)
    else:
        if encoding is not None:
            raise TypeError("quote() doesn't support 'encoding' for bytes")
        if errors is not None:
            raise TypeError("quote() doesn't support 'errors' for bytes")
        data = string
    return quote_from_bytes(data, safe)


def quote_plus(string: str | bytes, safe: str = "", encoding: str | None = None, errors: str | None = None) -> str:
    """Like quote(), but also replace ' ' with '+', as required for quoting
    HTML form values.
    """
    return quote(string, safe + " ", encoding, errors).replace(" ", "+")


def _hex_value(c: int) -> int:
    if 48 <= c <= 57:
        return c - 48
    if 65 <= c <= 70:
        return c - 55
    if 97 <= c <= 102:
        return c - 87
    return -1


def unquote_to_bytes(string: str | bytes) -> bytes:
    """unquote_to_bytes('abc%20def') -> b'abc def'."""
    if isinstance(string, str):
        data = string.encode("utf-8")
    else:
        data = string
    bits = data.split(b"%")
    if len(bits) == 1:
        return data
    res = bytearray(bits[0])
    for item in bits[1:]:
        high = _hex_value(item[0]) if len(item) >= 2 else -1
        low = _hex_value(item[1]) if len(item) >= 2 else -1
        if high >= 0 and low >= 0:
            res.append(high * 16 + low)
            res.extend(item[2:])
        else:
            res.append(37)
            res.extend(item)
    return bytes(res)


def unquote(string: str, encoding: str = "utf-8", errors: str = "replace") -> str:
    """Replace %xx escapes by their single-character equivalent. The optional
    encoding and errors parameters specify how to decode percent-encoded
    sequences into Unicode characters, as accepted by the bytes.decode()
    method.

    unquote('abc%20def') -> 'abc def'.
    """
    if "%" not in string:
        return string
    # each run of ASCII characters is unquoted and decoded; the others are kept as they are
    out: list[str] = []
    n = len(string)
    start = 0
    while start < n:
        end = start
        ascii = ord(string[start]) < 128
        while end < n and (ord(string[end]) < 128) == ascii:
            end += 1
        part = string[start:end]
        out.append(_decode(unquote_to_bytes(part), encoding, errors) if ascii else part)
        start = end
    return "".join(out)


def unquote_plus(string: str, encoding: str = "utf-8", errors: str = "replace") -> str:
    """Like unquote(), but also replace plus signs by spaces, as required for
    unquoting HTML form values.

    unquote_plus('%7e/abc+def') -> '~/abc def'
    """
    return unquote(string.replace("+", " "), encoding, errors)


def urlencode[V: (str, int, float, bool)](query: dict[str, V], doseq: bool = False, safe: str = "",
                                          encoding: str | None = None, errors: str | None = None) -> str:
    """Encode a dict into a URL query string."""
    out: list[str] = []
    for k, v in query.items():
        out.append(quote_plus(k, safe, encoding, errors) + "=" + quote_plus(str(v), safe, encoding, errors))
    return "&".join(out)


def parse_qsl(qs: str, keep_blank_values: bool = False, strict_parsing: bool = False, encoding: str = "utf-8",
              errors: str = "replace", max_num_fields: int | None = None,
              separator: str = "&") -> list[tuple[str, str]]:
    """Parse a query given as a string argument into a list of name, value
    pairs.
    """
    if not separator:
        raise ValueError("Separator must be of type string or bytes.")
    r: list[tuple[str, str]] = []
    if not qs:
        return r
    # If max_num_fields is defined then check that the number of fields
    # is less than max_num_fields. This prevents a memory exhaustion DOS
    # attack via post bodies with many fields
    if max_num_fields is not None:
        if max_num_fields < 1 + qs.count(separator):
            raise ValueError("Max number of fields exceeded")
    for name_value in qs.split(separator):
        if name_value or strict_parsing:
            name, has_eq, value = name_value.partition("=")
            if not has_eq and strict_parsing:
                raise ValueError(f"bad query field: {name_value!r}")
            if value or keep_blank_values:
                r.append((unquote_plus(name, encoding, errors), unquote_plus(value, encoding, errors)))
    return r


def parse_qs(qs: str, keep_blank_values: bool = False, strict_parsing: bool = False, encoding: str = "utf-8",
             errors: str = "replace", max_num_fields: int | None = None,
             separator: str = "&") -> dict[str, list[str]]:
    """Parse a query given as a string argument.

    Returns a dictionary.
    """
    result: dict[str, list[str]] = {}
    for name, value in parse_qsl(qs, keep_blank_values, strict_parsing, encoding, errors, max_num_fields, separator):
        if name in result:
            result[name].append(value)
        else:
            result[name] = [value]
    return result


# ---- the host part of a netloc

def _userinfo(netloc: str) -> tuple[str | None, str | None]:
    userinfo, have_info, _ = netloc.rpartition("@")
    if not have_info:
        return None, None
    username, have_password, password = userinfo.partition(":")
    return username, password if have_password else None


def _hostinfo(netloc: str) -> tuple[str, str | None]:
    hostinfo = netloc.rpartition("@")[2]
    _, have_open_br, bracketed = hostinfo.partition("[")
    if have_open_br:
        hostname, _, port = bracketed.partition("]")
        port = port.partition(":")[2]
    else:
        hostname, _, port = hostinfo.partition(":")
    return hostname, port if port else None


def _hostname(netloc: str) -> str | None:
    hostname = _hostinfo(netloc)[0]
    if not hostname:
        return None
    # Scoped IPv6 address may have zone info, which must not be lowercased
    name, percent, zone = hostname.partition("%")
    return name.lower() + percent + zone


def _port(netloc: str) -> int | None:
    port = _hostinfo(netloc)[1]
    if port is None:
        return None
    if not (port.isdigit() and port.isascii()):
        raise ValueError(f"Port could not be cast to integer value as {port!r}")
    number = int(port)
    if not 0 <= number <= 65535:
        raise ValueError("Port out of range 0-65535")
    return number


class DefragResult(NamedTuple):
    url: str
    fragment: str

    def geturl(self) -> str:
        return self.url + "#" + self.fragment if self.fragment else self.url


class SplitResult(NamedTuple):
    scheme: str
    netloc: str
    path: str
    query: str
    fragment: str

    @property
    def username(self) -> str | None:
        return _userinfo(self.netloc)[0]

    @property
    def password(self) -> str | None:
        return _userinfo(self.netloc)[1]

    @property
    def hostname(self) -> str | None:
        return _hostname(self.netloc)

    @property
    def port(self) -> int | None:
        return _port(self.netloc)

    def geturl(self) -> str:
        return _unsplit(self.scheme, self.netloc, self.path, self.query, self.fragment)


class ParseResult(NamedTuple):
    scheme: str
    netloc: str
    path: str
    params: str
    query: str
    fragment: str

    @property
    def username(self) -> str | None:
        return _userinfo(self.netloc)[0]

    @property
    def password(self) -> str | None:
        return _userinfo(self.netloc)[1]

    @property
    def hostname(self) -> str | None:
        return _hostname(self.netloc)

    @property
    def port(self) -> int | None:
        return _port(self.netloc)

    def geturl(self) -> str:
        return _unsplit(self.scheme, self.netloc, self.path, self.query, self.fragment, self.params)


# ---- splitting

def _is_ipv4(s: str) -> bool:
    parts = s.split(".")
    if len(parts) != 4:
        return False
    for p in parts:
        if not (p and len(p) <= 3 and p.isascii() and p.isdigit()):
            return False
        if (len(p) > 1 and p[0] == "0") or int(p) > 255:
            return False
    return True


def _is_ipv6(s: str) -> bool:
    """as ipaddress.IPv6Address reads it, a zone included"""
    address, percent, zone = s.partition("%")
    if percent and (not zone or "%" in zone):
        return False
    if "/" in s:
        return False
    parts = address.split(":")
    if len(parts) < 3:
        return False
    if "." in parts[-1]:
        if not _is_ipv4(parts[-1]):
            return False
        parts.pop()
        parts.append("0")
        parts.append("0")
    if len(parts) > 9:
        return False
    skip = -1
    for i in range(1, len(parts) - 1):
        if not parts[i]:
            if skip >= 0:
                return False
            skip = i
    before = 0
    after = 0
    if skip >= 0:
        before = skip
        after = len(parts) - skip - 1
        if not parts[0]:
            before -= 1
            if before:
                return False
        if not parts[-1]:
            after -= 1
            if after:
                return False
        if 8 - (before + after) < 1:
            return False
    elif len(parts) != 8 or not parts[0] or not parts[-1]:
        return False
    for part in parts:
        if len(part) > 4:
            return False
        for c in part:
            if c not in "0123456789abcdefABCDEF":
                return False
    return True


def _check_bracketed_host(hostname: str) -> None:
    if hostname.startswith("v"):
        # an IPvFuture: v, hex digits, a dot and more, on one line
        version, dot, rest = hostname[1:].partition(".")
        good = bool(version) and bool(dot) and bool(rest) and "\n" not in rest
        for c in version:
            if c not in "0123456789abcdefABCDEF":
                good = False
        if not good:
            raise ValueError("IPvFuture address is invalid")
    elif _is_ipv4(hostname):
        raise ValueError("An IPv4 address cannot be in brackets")
    elif not _is_ipv6(hostname):
        raise ValueError(f"{hostname!r} does not appear to be an IPv4 or IPv6 address")


def _check_bracketed_netloc(netloc: str) -> None:
    hostname_and_port = netloc.rpartition("@")[2]
    before_bracket, have_open_br, bracketed = hostname_and_port.partition("[")
    if have_open_br:
        if before_bracket:
            raise ValueError("Invalid IPv6 URL")
        hostname, _, port = bracketed.partition("]")
        if port and not port.startswith(":"):
            raise ValueError("Invalid IPv6 URL")
    else:
        hostname, _, port = hostname_and_port.partition(":")
    _check_bracketed_host(hostname)


def _split(url: str, scheme: str | None, allow_fragments: bool) -> tuple[str | None, str | None, str, str | None, str | None]:
    """the parts of a URL, None for one that is not there"""
    # Only lstrip url as some applications rely on preserving trailing space
    url = url.lstrip(_C0_CONTROL_OR_SPACE)
    url = url.replace("\t", "").replace("\r", "").replace("\n", "")
    if scheme is not None:
        scheme = scheme.strip(_C0_CONTROL_OR_SPACE).replace("\t", "").replace("\r", "").replace("\n", "")
    netloc: str | None = None
    query: str | None = None
    fragment: str | None = None
    i = url.find(":")
    if i > 0 and url[0].isascii() and url[0].isalpha():
        valid = True
        for c in url[:i]:
            if c not in _scheme_chars:
                valid = False
                break
        if valid:
            scheme, url = url[:i].lower(), url[i + 1:]
    if url[:2] == "//":
        delim = len(url)  # position of end of domain part of url, default is end
        for c in "/?#":  # look for delimiters; the order is NOT important
            found = url.find(c, 2)
            if found >= 0:
                delim = min(delim, found)
        host, url = url[2:delim], url[delim:]
        if ("[" in host and "]" not in host) or ("]" in host and "[" not in host):
            raise ValueError("Invalid IPv6 URL")
        if "[" in host and "]" in host:
            _check_bracketed_netloc(host)
        netloc = host
    if allow_fragments and "#" in url:
        url, _, rest = url.partition("#")
        fragment = rest
    if "?" in url:
        url, _, rest = url.partition("?")
        query = rest
    if netloc is not None and not netloc.isascii():
        for c in netloc:
            if c in _NFKC_DELIMITERS:
                raise ValueError("netloc '" + netloc + "' contains invalid characters under NFKC normalization")
    return scheme, netloc, url, query, fragment


def _join_parts(scheme: str | None, netloc: str | None, url: str, query: str | None, fragment: str | None) -> str:
    if netloc is not None:
        if url and url[:1] != "/":
            url = "/" + url
        url = "//" + netloc + url
    elif url[:2] == "//":
        url = "//" + url
    if scheme is not None and scheme:
        url = scheme + ":" + url
    if query is not None:
        url = url + "?" + query
    if fragment is not None:
        url = url + "#" + fragment
    return url


def _unsplit(scheme: str, netloc: str, url: str, query: str, fragment: str, params: str = "") -> str:
    """urlunsplit() of the parts (urlunparse()'s with params): an empty one is not there"""
    host: str | None = netloc
    if not netloc:
        if scheme and scheme in _uses_netloc and (not url or url[:1] == "/"):
            host = ""
        else:
            host = None
    if params:
        url = url + ";" + params
    return _join_parts(scheme if scheme else None, host, url, query if query else None,
                       fragment if fragment else None)


def urlsplit(url: str, scheme: str = "", allow_fragments: bool = True) -> SplitResult:
    """Parse a URL into 5 components:
    <scheme>://<netloc>/<path>?<query>#<fragment>

    The result is a named 5-tuple with fields corresponding to the
    above. It is either a SplitResult or SplitResultBytes object,
    depending on the type of the url parameter.

    Snakehead: of str; % escapes are not expanded.
    """
    found, netloc, path, query, fragment = _split(url, scheme, allow_fragments)
    return SplitResult("" if found is None else found, "" if netloc is None else netloc, path,
                       "" if query is None else query, "" if fragment is None else fragment)


def urlparse(url: str, scheme: str = "", allow_fragments: bool = True) -> ParseResult:
    """Parse a URL into 6 components:
    <scheme>://<netloc>/<path>;<params>?<query>#<fragment>

    The result is a named 6-tuple with fields corresponding to the
    above.

    Snakehead: of str; % escapes are not expanded.
    """
    split = urlsplit(url, scheme, allow_fragments)
    path = split.path
    params = ""
    if split.scheme in _uses_params and ";" in path:
        if "/" in path:
            i = path.find(";", path.rfind("/"))
        else:
            i = path.find(";")
        if i >= 0:
            path, params = path[:i], path[i + 1:]
    return ParseResult(split.scheme, split.netloc, path, params, split.query, split.fragment)


def urlunsplit(components: tuple[str, str, str, str, str] | SplitResult) -> str:
    """Combine the elements of a tuple as returned by urlsplit() into a
    complete URL as a string.
    """
    if isinstance(components, SplitResult):
        return components.geturl()
    scheme, netloc, url, query, fragment = components
    return _unsplit(scheme, netloc, url, query, fragment)


def urlunparse(components: tuple[str, str, str, str, str, str] | ParseResult) -> str:
    """Put a parsed URL back together again.
    """
    if isinstance(components, ParseResult):
        return components.geturl()
    scheme, netloc, url, params, query, fragment = components
    return _unsplit(scheme, netloc, url, query, fragment, params)


def urljoin(base: str, url: str, allow_fragments: bool = True) -> str:
    """Join a base URL and a possibly relative URL to form an absolute
    interpretation of the latter.
    """
    if not base:
        return url
    if not url:
        return base
    bscheme, bnetloc, bpath, bquery, bfragment = _split(base, None, allow_fragments)
    scheme, netloc, path, query, fragment = _split(url, None, allow_fragments)
    if scheme is None:
        scheme = bscheme
    kind = "" if scheme is None else scheme
    if scheme != bscheme or (kind and kind not in _uses_relative):
        return url
    if kind in _uses_netloc:
        if netloc is not None and netloc != "":
            return _join_parts(scheme, netloc, path, query, fragment)
        netloc = bnetloc
    if not path:
        path = bpath
        if query is None:
            query = bquery
            if fragment is None:
                fragment = bfragment
        return _join_parts(scheme, netloc, path, query, fragment)
    base_parts = bpath.split("/")
    if base_parts[-1] != "":
        # the last item is not a directory, so will not be taken into account
        # in resolving the relative path
        base_parts.pop()
    # for rfc3986, ensure that all base path is above the root
    segments = path.split("/")
    if path[:1] != "/":
        segments = base_parts + segments
        # filter out elements that would cause redundant slashes on re-resolving
        # the resulting path
        if len(segments) > 2:
            segments = [segments[0], *[s for s in segments[1:-1] if s], segments[-1]]
    resolved: list[str] = []
    for seg in segments:
        if seg == "..":
            if resolved:
                resolved.pop()
        elif seg != ".":
            resolved.append(seg)
    if segments[-1] == "." or segments[-1] == "..":
        # do some post-processing here. if the last element is a relative dir,
        # then we need to append the trailing '/'
        resolved.append("")
    joined = "/".join(resolved)
    return _join_parts(scheme, netloc, joined if joined else "/", query, fragment)


def urldefrag(url: str) -> DefragResult:
    """Removes any existing fragment from URL.

    Returns a tuple of the defragmented URL and the fragment.  If
    the URL contained no fragments, the second element is the
    empty string.
    """
    frag: str | None = ""
    defrag = url
    if "#" in url:
        s, n, p, q, frag = _split(url, None, True)
        defrag = _join_parts(s, n, p, q, None)
    return DefragResult(defrag, "" if frag is None else frag)
