# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""The headers of HTTP: what http.client's HTTPMessage and wsgiref have of CPython's package email. Not a module of CPython's.

A message here has headers alone, no body: the mapping of names to values, whose names are found in any case, the values that
occur more than once, the content type and the parameters of a header. A long line is not folded by as_string(), and RFC 2231's
encoded parameters are left as they are.

The logic and the docstrings are CPython 3.14's Lib/email/message.py, Lib/email/feedparser.py, Lib/email/_policybase.py and Lib/email/utils.py.
Copyright (C) 2001-2010 Python Software Foundation; All Rights Reserved. Used under the PSF
License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: one class, without a body.
"""

from collections.abc import Iterator
from datetime import date
from time import time
from typing import Any, overload

__all__ = ["Message", "formatdate", "parse"]


def _unquote(text):
    """Remove quotes from a string."""
    if len(text) > 1:
        if text.startswith('"') and text.endswith('"'):
            return text[1:-1].replace("\\\\", "\\").replace('\\"', '"')
        if text.startswith("<") and text.endswith(">"):
            return text[1:-1]
    return text


def _parameters(text):
    """The parts of a header between its semicolons, those in quotes left out."""
    text = ";" + text
    out = []
    while text[:1] == ";":
        text = text[1:]
        end = text.find(";")
        while end > 0 and (text.count('"', 0, end) - text.count('\\"', 0, end)) % 2:
            end = text.find(";", end + 1)
        if end < 0:
            end = len(text)
        f = text[:end]
        if "=" in f:
            i = f.index("=")
            f = f[:i].strip().lower() + "=" + f[i + 1 :].strip()
        out.append(f.strip())
        text = text[end:]
    return out


def _quoted(value):
    for c in value:
        if c in ' \t\r\n()<>@,;:\\"/[]?=':
            return '"%s"' % value.replace("\\", "\\\\").replace('"', '\\"')
    return value


def _with_parameter(name, value):
    if value is not None and len(value) > 0:
        return "%s=%s" % (name, _quoted(value))
    return name


class Message:
    """The headers of a message: a mapping whose names keep their case, and are found in any."""

    def __init__(self) -> None:
        self._headers: Any = []

    def __str__(self) -> str:
        """Return the entire formatted message as a string."""
        return self.as_string()

    def as_string(self, unixfrom: bool = False, maxheaderlen: int = 0) -> str:
        """Return the entire formatted message as a string."""
        out = []
        for k, v in self._headers:
            out.append(k + ": " + v + "\n")
        return "".join(out) + "\n"

    def as_bytes(self, unixfrom: bool = False) -> bytes:
        """Return the entire formatted message as a bytes object."""
        return self.as_string().encode("utf-8", "surrogateescape")

    def __bytes__(self) -> bytes:
        return self.as_bytes()

    def __len__(self) -> int:
        """Return the total number of headers, including duplicates."""
        return len(self._headers)

    def __getitem__(self, name: str) -> Any:
        """Get a header value.

        Return None if the header is missing instead of raising an exception.
        """
        return self.get(name)

    def __setitem__(self, name: str, val: Any) -> None:
        """Set the value of a header.

        Note: this does not overwrite an existing header with the same field
        name.  Use __delitem__() first to delete any existing headers.
        """
        self._headers.append((name, str(val)))

    def __delitem__(self, name: str) -> None:
        """Delete all occurrences of a header, if present.

        Does not raise an exception if the header is missing.
        """
        name = name.lower()
        kept = []
        for k, v in self._headers:
            if k.lower() != name:
                kept.append((k, v))
        self._headers = kept

    def __contains__(self, name: object) -> bool:
        if not isinstance(name, str):
            return False
        wanted = name.lower()
        for k, _ in self._headers:
            if k.lower() == wanted:
                return True
        return False

    def __iter__(self) -> Iterator[Any]:
        for k, _ in self._headers:
            yield k

    def keys(self) -> list[str]:
        """Return a list of all the message's header field names."""
        return [k for k, v in self._headers]

    def values(self) -> list[str]:
        """Return a list of all the message's header values."""
        return [v for k, v in self._headers]

    def items(self) -> list[tuple[str, str]]:
        """Get all the message's header fields and values."""
        return [(k, v) for k, v in self._headers]

    @overload
    def get(self, name: str) -> str | None: ...
    @overload
    def get(self, name: str, failobj: str) -> str: ...
    @overload
    def get(self, name: str, failobj: Any) -> Any: ...
    def get(self, name: str, failobj: Any = None) -> Any:
        """Get a header value.

        Like __getitem__() but return failobj instead of None when the field
        is missing.
        """
        name = name.lower()
        for k, v in self._headers:
            if k.lower() == name:
                return v
        return failobj

    def get_all(self, name: str, failobj: Any = None) -> Any:
        """Return a list of all the values for the named field.

        If no such fields exist, failobj is returned (defaults to None).
        """
        name = name.lower()
        values = []
        for k, v in self._headers:
            if k.lower() == name:
                values.append(v)
        return values if values else failobj

    def add_header(self, _name: str, _value: Any, **_params: Any) -> None:
        """Extended header setting.

        name is the header field to add.  keyword arguments can be used to set
        additional parameters for the header field, with underscores converted
        to dashes.
        """
        parts = []
        for k, v in _params.items():
            k = k.replace("_", "-")
            parts.append(k if v is None else _with_parameter(k, v))
        if _value is not None:
            parts.insert(0, _value)
        self[_name] = "; ".join(parts)

    def replace_header(self, _name: str, _value: Any) -> None:
        """Replace a header.

        Replace the first matching header found in the message, retaining
        header order and case.  If no matching header was found, a KeyError is
        raised.
        """
        wanted = _name.lower()
        for i in range(len(self._headers)):
            k = self._headers[i][0]
            if k.lower() == wanted:
                self._headers[i] = (k, str(_value))
                return
        raise KeyError(_name)

    # -- the content type

    def get_content_type(self) -> str:
        """Return the message's content type.

        The returned string is coerced to lower case of the form
        'maintype/subtype'.  If there was no Content-Type header in the
        message, the default type as given by get_default_type() will be
        returned."""
        value = self.get("content-type")
        if value is None:
            # This should have no parameters
            return "text/plain"
        ctype = value.split(";", 1)[0].lower().strip()
        # RFC 2045, section 5.2 says if its invalid, use text/plain
        if ctype.count("/") != 1:
            return "text/plain"
        return ctype

    def get_content_maintype(self) -> str:
        """Return the message's main content type."""
        return self.get_content_type().split("/")[0]

    def get_content_subtype(self) -> str:
        """Returns the message's sub-content type."""
        return self.get_content_type().split("/")[1]

    def get_params(self, failobj: Any = None, header: str = "content-type", unquote: bool = True) -> Any:
        """Return the message's Content-Type parameters, as a list.

        The elements of the returned list are 2-tuples of key/value pairs, as
        split on the '=' sign.  The left hand side of the '=' is the key,
        while the right hand side is the value.  If there is no '=' sign in
        the parameter the value is the empty string.
        """
        value = self.get(header)
        if value is None:
            return failobj
        out = []
        for p in _parameters(value):
            if "=" in p:
                name, val = p.split("=", 1)
                name = name.strip()
                val = val.strip()
            else:
                # Must have been a bare attribute
                name = p.strip()
                val = ""
            out.append((name, _unquote(val) if unquote else val))
        return out

    def get_param(self, param: str, failobj: Any = None, header: str = "content-type", unquote: bool = True) -> Any:
        """Return the parameter value if found in the Content-Type header."""
        if header not in self:
            return failobj
        for k, v in self.get_params(None, header, unquote):
            if k.lower() == param.lower():
                return v
        return failobj

    def get_content_charset(self, failobj: Any = None) -> Any:
        """Return the charset parameter of the Content-Type header.

        The returned string is always coerced to lower case.  If there is no
        Content-Type header, or if that header has no charset parameter,
        failobj is returned.
        """
        charset = self.get_param("charset")
        if charset is None or not charset.isascii():
            return failobj
        # RFC 2046, $4.1.2 says charsets are not case sensitive
        return charset.lower()

    def get_filename(self, failobj: Any = None) -> Any:
        """Return the filename associated with the payload if present.

        The filename is extracted from the Content-Disposition header's
        'filename' parameter, and it is unquoted.  If that header is missing
        the 'filename' parameter, this method falls back to looking for the
        'name' parameter.
        """
        name = self.get_param("filename", None, "content-disposition")
        if name is None:
            name = self.get_param("name", None, "content-type")
        return failobj if name is None else name.strip()

    def get_boundary(self, failobj: Any = None) -> Any:
        """Return the boundary associated with the payload if present."""
        boundary = self.get_param("boundary")
        return failobj if boundary is None else boundary.rstrip()

    def set_type(self, type: str, header: str = "Content-Type", requote: bool = True) -> None:
        """Set the main type and subtype for the Content-Type header."""
        if type.count("/") != 1:
            raise ValueError
        params = self.get_params(None, header, requote)
        del self[header]
        text = type
        for p, v in (params or [])[1:]:
            text += "; " + _with_parameter(p, v)
        self[header] = text


def _is_header(line):
    """Whether a line begins a header: a name of visible characters before a colon."""
    i = line.find(":")
    if i < 0:
        return False
    for c in line[:i]:
        if not "!" <= c <= "~":
            return False
    return True


def parse(message: Any, text: str) -> Any:
    """The headers at the start of a text, into the message."""
    name = ""
    value = []
    for line in text.splitlines(True) if "\r" not in text.replace("\r\n", "") else _lines(text):
        if line[0] in " \t":
            if name:
                value.append(line)
            continue
        if name:
            message._headers.append((name, "".join(value).rstrip("\r\n")))
            name = ""
        if line.startswith("From ") or line in ("\r\n", "\n", "\r"):
            if line.startswith("From "):
                continue
            break
        if not _is_header(line) or line[0] == ":":
            break
        name, rest = line.split(":", 1)
        value = [rest.lstrip(" \t\r\n")]
    if name:
        message._headers.append((name, "".join(value).rstrip("\r\n")))
    return message


def _lines(text):
    out = []
    at = 0
    while at < len(text):
        n = text.find("\n", at)
        r = text.find("\r", at)
        end = len(text) if n < 0 and r < 0 else n + 1 if r < 0 or 0 <= n < r else r + 2 if text[r + 1 : r + 2] == "\n" else r + 1
        out.append(text[at:end])
        at = end
    return out


def formatdate(timeval: Any = None, localtime: bool = False, usegmt: bool = False) -> str:
    """Returns a date string as specified by RFC 2822, e.g.:

    Fri, 09 Nov 2001 01:08:47 -0000

    Optional timeval if given is a floating-point time value as accepted by
    gmtime() and localtime(), otherwise the current time is used. usegmt=True means that the zone is
    written as an ascii string "GMT". Snakehead: always UTC.
    """
    seconds = int(time() if timeval is None else timeval)
    day = date.fromordinal(719163 + seconds // 86400)
    rest = seconds % 86400
    return "%s, %02d %s %04d %02d:%02d:%02d %s" % (
        ("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")[day.weekday()], day.day,
        ("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")[day.month - 1], day.year,
        rest // 3600, rest // 60 % 60, rest % 60, "GMT" if usegmt else "-0000")
