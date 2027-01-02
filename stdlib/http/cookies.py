# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
r"""
Here's a sample session to show how to use this module.
At the moment, this is the only documentation.

The Basics
----------

Importing is easy...

   >>> from http import cookies

Most of the time you start by creating a cookie.

   >>> C = cookies.SimpleCookie()

Once you've created your Cookie, you can add values just as if it were
a dictionary.

   >>> C = cookies.SimpleCookie()
   >>> C["fig"] = "newton"
   >>> C["sugar"] = "wafer"
   >>> C.output()
   'Set-Cookie: fig=newton\r\nSet-Cookie: sugar=wafer'

Notice that the printable representation of a Cookie is the
appropriate format for a Set-Cookie: header.  This is the
default behavior.  You can change the header and printed
attributes by using the .output() function

   >>> C = cookies.SimpleCookie()
   >>> C["rocky"] = "road"
   >>> C["rocky"]["path"] = "/cookie"
   >>> print(C.output(header="Cookie:"))
   Cookie: rocky=road; Path=/cookie
   >>> print(C.output(attrs=[], header="Cookie:"))
   Cookie: rocky=road

The load() method of a Cookie extracts cookies from a string.  In a
CGI script, you would use this method to extract the cookies from the
HTTP_COOKIE environment variable.

   >>> C = cookies.SimpleCookie()
   >>> C.load("chips=ahoy; vienna=finger")
   >>> C.output()
   'Set-Cookie: chips=ahoy\r\nSet-Cookie: vienna=finger'

The load() method is darn-tootin smart about identifying cookies
within a string.  Escaped quotation marks, nested semicolons, and other
such trickeries do not confuse it.

   >>> C = cookies.SimpleCookie()
   >>> C.load('keebler="E=everybody; L=\\"Loves\\"; fudge=;";')
   >>> print(C)
   Set-Cookie: keebler="E=everybody; L=\"Loves\"; fudge=;"

Each element of the Cookie also supports all of the RFC 2109
Cookie attributes.  Here's an example which sets the Path
attribute.

   >>> C = cookies.SimpleCookie()
   >>> C["oreo"] = "doublestuff"
   >>> C["oreo"]["path"] = "/"
   >>> print(C)
   Set-Cookie: oreo=doublestuff; Path=/

Each dictionary element has a 'value' attribute, which gives you
back the value associated with the key.

   >>> C = cookies.SimpleCookie()
   >>> C["twix"] = "none for you"
   >>> C["twix"].value
   'none for you'

The SimpleCookie expects that all values should be standard strings.
Just to be sure, SimpleCookie invokes the str() builtin to convert
the value to a string, when the values are set dictionary-style.

   >>> C = cookies.SimpleCookie()
   >>> C["number"] = 7
   >>> C["string"] = "seven"
   >>> C["number"].value
   '7'
   >>> C["string"].value
   'seven'
   >>> C.output()
   'Set-Cookie: number=7\r\nSet-Cookie: string=seven'

Finis.

Snakehead: a Morsel and a cookie are mappings with a dict's methods, and no dicts. Their pickled form is not there.

The classes are those of CPython 3.14's Lib/http/cookies.py, which has
Copyright 2000 by Timothy O'Malley <timo@alum.mit.edu>
All Rights Reserved: used under the terms of its permission notice (runtime/THIRD-PARTY-NOTICES.txt), and
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF
License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: type annotations; the
regular expressions are functions.
"""

from collections.abc import Iterator
from time import time
from typing import Any
from urllib.parse import quote

from _http_message import formatdate

__all__ = ["CookieError", "BaseCookie", "SimpleCookie", "Morsel"]


class CookieError(Exception):
    pass


# These quoting routines conform to the RFC2109 specification, which in
# turn references the character definitions from RFC2068.  They provide
# a two-way quoting algorithm.  Any non-text character is translated
# into a 4 character sequence: a forward-slash followed by the
# three-digit octal equivalent of the character.  Any '\\' or '"' is
# quoted with a preceding '\\' slash.
# Because of the way browsers really handle cookies (as opposed to what
# the RFC says) we also encode "," and ";".

_LETTERS: str = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
_LEGAL: str = _LETTERS + "!#$%&'*+-.^_`|~:"
_UNESCAPED: str = _LEGAL + " ()/<=>?@[]{}"
# This used to be strict parsing based on the RFC2109 and RFC2068
# specifications.  I have since discovered that MSIE 3.0x doesn't
# follow the character rules outlined in those specs.  As a
# result, the parsing rules here are less strict.
_KEY: str = _LETTERS + "_!#%&'~`><@,:/$*+-.^|)(?}{="
_VALUE: str = _KEY + "[]"
_SPACE: str = " \t\n\r\f\v"


def _all_of(text, allowed):
    for c in text:
        if c not in allowed:
            return False
    return True


def _is_legal_key(text):
    return len(text) > 0 and _all_of(text, _LEGAL)


def _has_control_character(*values):
    """Detects control characters within a value.
    Supports any type, as header values can be any type.
    """
    for v in values:
        for c in str(v):
            if c < " " or c == "\x7f":
                return True
    return False


def _quote(text):
    r"""Quote a string for use in a cookie header.

    If the string does not need to be double-quoted, then just return the
    string.  Otherwise, surround the string in doublequotes and quote
    (with a \) special characters.
    """
    if text is None or _is_legal_key(text):
        return text
    out = []
    for c in text:
        if c == '"' or c == "\\":
            out.append("\\" + c)
        elif c in _UNESCAPED or c > "\xff":
            out.append(c)
        else:
            out.append("\\%03o" % ord(c))
    return '"' + "".join(out) + '"'


def _unquote(text):
    # If there aren't any doublequotes,
    # then there can't be any special characters.  See RFC 2109.
    if text is None or len(text) < 2 or text[0] != '"' or text[-1] != '"':
        return text
    # Check for special sequences.  Examples:
    #    \\012 --> \\n
    #    \\"   --> "
    text = text[1:-1]
    if "\\" not in text:
        return text
    out = []
    i = 0
    while i < len(text):
        c = text[i]
        digits = text[i + 1 : i + 4]
        if c != "\\" or i + 1 == len(text) or digits[:1] == "\n":
            out.append(c)
            i += 1
        elif len(digits) == 3 and digits[0] in "0123" and _all_of(digits, "01234567"):
            out.append(chr(int(digits, 8)))
            i += 4
        else:
            out.append(digits[0])
            i += 2
    return "".join(out)


class _Mapping:
    """What a Morsel and a cookie have of a dict."""

    def __init__(self) -> None:
        self._snk_items: Any = {}

    def __getitem__(self, key: Any) -> Any:
        return self._snk_items[key]

    def __delitem__(self, key: Any) -> None:
        del self._snk_items[key]

    def __contains__(self, key: object) -> bool:
        return key in self._snk_items

    def __len__(self) -> int:
        return len(self._snk_items)

    def __iter__(self) -> Iterator[Any]:
        for k in self._snk_items:
            yield k

    def get(self, key: Any, default: Any = None) -> Any:
        return self._snk_items.get(key, default)

    def keys(self) -> list[Any]:
        return list(self._snk_items)

    def values(self) -> list[Any]:
        return [self._snk_items[k] for k in self._snk_items]

    def items(self) -> list[Any]:
        return [(k, self._snk_items[k]) for k in self._snk_items]

    def pop(self, key: Any, default: Any = None) -> Any:
        return self._snk_items.pop(key, default)

    def clear(self) -> None:
        self._snk_items = {}


# RFC 2109 lists these attributes as reserved:
#   path       comment         domain
#   max-age    secure      version
#
# For historical reasons, these attributes are also reserved:
#   expires
#
# This is an extension from Microsoft:
#   httponly
#
# This dictionary provides a mapping from the lowercase
# variant on the left to the appropriate traditional
# formatting on the right.
_RESERVED = {
    "expires": "expires",
    "path": "Path",
    "comment": "Comment",
    "domain": "Domain",
    "max-age": "Max-Age",
    "secure": "Secure",
    "httponly": "HttpOnly",
    "version": "Version",
    "samesite": "SameSite",
    "partitioned": "Partitioned",
}
_FLAGS = ("secure", "httponly", "partitioned")


class Morsel(_Mapping):
    """A class to hold ONE (key, value) pair.

    In a cookie, each such pair may have several attributes, so this class is
    used to keep the attributes associated with the appropriate key,value pair.
    This class also includes a coded_value attribute, which is used to hold
    the network representation of the value.
    """

    def __init__(self) -> None:
        super().__init__()
        # Set defaults
        self._key: Any = None
        self._value: Any = None
        self._coded_value: Any = None
        # Set default attributes
        for k in _RESERVED:
            self._snk_items[k] = ""

    @property
    def key(self) -> Any:
        return self._key

    @property
    def value(self) -> Any:
        return self._value

    @property
    def coded_value(self) -> Any:
        return self._coded_value

    def __setitem__(self, K: str, V: Any) -> None:
        K = K.lower()
        if K not in _RESERVED:
            raise CookieError("Invalid attribute %r" % (K,))
        if _has_control_character(K, V):
            raise CookieError(f"Control characters are not allowed in cookies {K!r} {V!r}")
        self._snk_items[K] = V

    def setdefault(self, key: str, val: Any = None) -> Any:
        key = key.lower()
        if key not in _RESERVED:
            raise CookieError("Invalid attribute %r" % (key,))
        if _has_control_character(key, val):
            raise CookieError("Control characters are not allowed in cookies %r %r" % (key, val))
        if key not in self._snk_items:
            self._snk_items[key] = val
        return self._snk_items[key]

    def __eq__(self, morsel: object) -> bool:
        if not isinstance(morsel, Morsel):
            return False
        return (self._snk_items == morsel._snk_items and self._value == morsel._value and self._key == morsel._key
                and self._coded_value == morsel._coded_value)

    def copy(self) -> "Morsel":
        morsel = Morsel()
        morsel._snk_items = dict(self._snk_items)
        morsel._key = self._key
        morsel._value = self._value
        morsel._coded_value = self._coded_value
        return morsel

    def update(self, values: Any) -> None:
        for key, val in values.items():
            self[key] = val

    def isReservedKey(self, K: str) -> bool:
        return K.lower() in _RESERVED

    def set(self, key: str, val: Any, coded_val: Any) -> None:
        if key.lower() in _RESERVED:
            raise CookieError("Attempt to set a reserved key %r" % (key,))
        if not _is_legal_key(key):
            raise CookieError("Illegal key %r" % (key,))
        if _has_control_character(key, val, coded_val):
            raise CookieError("Control characters are not allowed in cookies %r %r %r" % (key, val, coded_val))

        # It's a good key, so save it.
        self._key = key
        self._value = val
        self._coded_value = coded_val

    def output(self, attrs: Any = None, header: str = "Set-Cookie:") -> str:
        return "%s %s" % (header, self.OutputString(attrs))

    def __str__(self) -> str:
        return self.output()

    def __repr__(self) -> str:
        return "<%s: %s>" % (self.__class__.__name__, self.OutputString())

    def js_output(self, attrs: Any = None) -> str:
        # Print javascript
        output_string = self.OutputString(attrs)
        if _has_control_character(output_string):
            raise CookieError("Control characters are not allowed in cookies")
        # Base64-encode value to avoid template
        # injection in cookie values.
        output_encoded = quote(str(output_string), "", "utf-8")
        return """
        <script type="text/javascript">
        <!-- begin hiding
        document.cookie = decodeURIComponent(\"%s\");
        // end hiding -->
        </script>
        """ % (output_encoded,)

    def OutputString(self, attrs: Any = None) -> str:
        # Build up our result
        #
        result = []

        # First, the key=value pair
        result.append("%s=%s" % (self._key, self._coded_value))

        # Now add any defined attributes
        if attrs is None:
            attrs = _RESERVED
        for key in sorted(self._snk_items):
            value = self._snk_items[key]
            if value == "" or key not in attrs:
                continue
            name = _RESERVED[key]
            if key == "expires" and isinstance(value, int):
                result.append("%s=%s" % (name, formatdate(time() + value, False, True)))
            elif key == "max-age" and isinstance(value, int):
                result.append("%s=%d" % (name, value))
            elif key == "comment" and isinstance(value, str):
                result.append("%s=%s" % (name, _quote(value)))
            elif key in _FLAGS:
                if value:
                    result.append(name)
            else:
                result.append("%s=%s" % (name, value))

        # Return the result
        return "; ".join(result)


# -- the text of a Cookie header ------------------------------------------------------------------


def _past_spaces(text, i):
    while i < len(text) and text[i] in _SPACE:
        i += 1
    return i


def _ended(text, i):
    """Where the next cookie begins after one that ends at i, before a space, a semicolon or the end; -1: it does not end there."""
    j = _past_spaces(text, i)
    if j < len(text) and text[j] == ";":
        return j + 1
    return j if j > i or j == len(text) else -1


def _date_end(text, i):
    """The end of a date there, "Wed, 09-Jun-2027 10:18:14 GMT", or -1."""
    comma = text.find(",", i)
    day = text[i:comma] if comma > 0 else ""
    if not _all_of(day, _LETTERS + "_") or not (len(day) == 3 or (6 <= len(day) <= 9 and day.endswith("day"))):
        return -1
    at = comma + 2
    if text[comma + 1 : at] not in _SPACE or at > len(text):
        return -1
    for n in (11, 10, 9):
        rest = text[at + n : at + n + 13]
        if (len(rest) == 13 and _all_of(text[at : at + n], _LETTERS + "_-" + _SPACE) and rest[0] in _SPACE and _all_of(rest[1:9], "0123456789:")
                and rest[9] in _SPACE and rest[10:] == "GMT"):
            return at + n + 13
    return -1


def _next_pair(text, i):
    """A key, its value (None: there is none) and where the next pair begins; None where there is no cookie."""
    start = _past_spaces(text, i)
    end = start
    while end < len(text) and text[end] in _KEY:
        end += 1
        j = _past_spaces(text, end)
        if j < len(text) and text[j] == "=":
            j = _past_spaces(text, j + 1)
            ends = []
            if j < len(text) and text[j] == '"':
                k = j + 1
                while k < len(text) and text[k] != '"':
                    k += 2 if text[k] == "\\" else 1
                if k < len(text):
                    ends.append(k + 1)
            else:
                k = _date_end(text, j)
                if k >= 0:
                    ends.append(k)
                k = j
                while k < len(text) and text[k] in _VALUE:
                    k += 1
                ends.append(k)
            for k in ends:
                after = _ended(text, k)
                if after >= 0:
                    return text[start:end], text[j:k], after
        after = _ended(text, end)
        if after >= 0:
            return text[start:end], None, after
    return None


# At long last, here is the cookie class.  Using this class is almost just like
# using a dictionary.  See this module's docstring for example usage.
#
class BaseCookie(_Mapping):
    """A container class for a set of Morsels."""

    def __init__(self, input: Any = None) -> None:
        super().__init__()
        if input:
            self.load(input)

    def value_decode(self, val: Any) -> Any:
        """real_value, coded_value = value_decode(STRING)
        Called prior to setting a cookie's value from the network
        representation.  The VALUE is the value read from HTTP
        header.
        Override this function to modify the behavior of cookies.
        """
        return val, val

    def value_encode(self, val: Any) -> Any:
        """real_value, coded_value = value_encode(VALUE)
        Called prior to setting a cookie's value from the dictionary
        representation.  The VALUE is the value being assigned.
        Override this function to modify the behavior of cookies.
        """
        strval = str(val)
        return strval, strval

    def __getitem__(self, key: str) -> Morsel:
        return self._snk_items[key]

    def keys(self) -> list[str]:
        return list(self._snk_items)

    def values(self) -> list[Morsel]:
        return [self._snk_items[k] for k in self._snk_items]

    def items(self) -> list[tuple[str, Morsel]]:
        return [(k, self._snk_items[k]) for k in self._snk_items]

    def __set(self, key, real_value, coded_value):
        """Private method for setting a cookie's value"""
        M = self._snk_items.get(key)
        if M is None:
            M = Morsel()
        M.set(key, real_value, coded_value)
        self._snk_items[key] = M

    def __setitem__(self, key: str, value: Any) -> None:
        """Dictionary style assignment."""
        if isinstance(value, Morsel):
            # allow assignment of constructed Morsels (e.g. for pickling)
            self._snk_items[key] = value
        else:
            rval, cval = self.value_encode(value)
            self.__set(key, rval, cval)

    def output(self, attrs: Any = None, header: str = "Set-Cookie:", sep: str = "\r\n") -> str:
        """Return a string suitable for HTTP."""
        result = []
        for key in sorted(self._snk_items):
            value_output = self._snk_items[key].output(attrs, header)
            if _has_control_character(value_output):
                raise CookieError("Control characters are not allowed in cookies")
            result.append(value_output)
        return sep.join(result)

    def __str__(self) -> str:
        return self.output()

    def __repr__(self) -> str:
        shown = []
        for key in sorted(self._snk_items):
            shown.append("%s=%s" % (key, repr(self._snk_items[key].value)))
        return "<%s: %s>" % (self.__class__.__name__, " ".join(shown))

    def js_output(self, attrs: Any = None) -> str:
        """Return a string suitable for JavaScript."""
        result = []
        for key in sorted(self._snk_items):
            result.append(self._snk_items[key].js_output(attrs))
        return "".join(result)

    def load(self, rawdata: Any) -> None:
        """Load cookies from a string (presumably HTTP_COOKIE) or
        from a dictionary.  Loading cookies from a dictionary 'd'
        is equivalent to calling:
            map(Cookie.__setitem__, d.keys(), d.values())
        """
        if isinstance(rawdata, str):
            self.__parse_string(rawdata)
        else:
            for key, value in rawdata.items():
                self[key] = value

    def __parse_string(self, text):
        i = 0                 # Our starting point
        parsed_items = []     # Parsed (whether it is an attribute, key, value) triples
        morsel_seen = False   # A key=value pair was previously encountered

        # We first parse the whole cookie string and reject it if it's
        # syntactically invalid (this helps avoid some classes of injection
        # attacks).
        while i < len(text):
            # Start looking for a cookie
            found = _next_pair(text, i)
            if found is None:
                # No more cookies
                break
            key, value, i = found
            lower = key.lower()
            if key[0] == "$":
                if not morsel_seen:
                    # We ignore attributes which pertain to the cookie
                    # mechanism as a whole, such as "$Version".
                    # See RFC 2965. (Does anyone care?)
                    continue
                parsed_items.append((True, key[1:], value))
            elif lower in _RESERVED:
                if not morsel_seen:
                    # Invalid cookie string
                    return
                if value is None:
                    if lower in _FLAGS:
                        parsed_items.append((True, key, True))
                    else:
                        # Invalid cookie string
                        return
                else:
                    parsed_items.append((True, key, _unquote(value)))
            elif value is not None:
                parsed_items.append((False, key, self.value_decode(value)))
                morsel_seen = True
            else:
                # Invalid cookie string
                return

        # The cookie string is valid, apply it.
        M = None         # current morsel
        for attribute, key, value in parsed_items:
            if attribute:
                M[key] = value
            else:
                rval, cval = value
                self.__set(key, rval, cval)
                M = self._snk_items[key]


class SimpleCookie(BaseCookie):
    """
    SimpleCookie supports strings as cookie values.  When setting
    the value using the dictionary assignment notation, SimpleCookie
    calls the builtin str() to convert the value to a string.  Values
    received from HTTP are kept as strings.
    """

    def value_decode(self, val: Any) -> Any:
        return _unquote(val), val

    def value_encode(self, val: Any) -> Any:
        strval = str(val)
        return strval, _quote(strval)
