# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""Manage HTTP Response Headers

Much of this module is red-handedly pilfered from email.message in the stdlib,
so portions are Copyright (C) 2001 Python Software Foundation, and were
written by Barry Warsaw.

Snakehead: CPython 3.14's Lib/wsgiref/headers.py. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF
License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: type annotations; the
searches for control characters are loops.
"""

from typing import Any

__all__ = ["Headers", "_disallowed"]


# Disallowed characters for headers and values.
# HTAB (\x09) is allowed in header values, but
# not in header names. (RFC 9110 Section 5.5)
def _disallowed(text, name):
    for c in text:
        if (c < " " and (name or c != "\t")) or c == "\x7f":
            return True
    return False


def _formatparam(param, value=None):
    """Convenience function to format and return a key=value pair.

    This will quote the value.
    """
    if value is not None and len(value) > 0:
        value = value.replace('\\', '\\\\').replace('"', '\\"')
        return '%s="%s"' % (param, value)
    else:
        return param


class Headers:
    """Manage a collection of HTTP response headers"""

    def __init__(self, headers: Any = None) -> None:
        headers = headers if headers is not None else []
        if not isinstance(headers, list):
            raise TypeError("Headers must be a list of name/value tuples")
        self._headers: Any = headers
        for k, v in headers:
            self._convert_string_type(k, True)
            self._convert_string_type(v, False)

    def _convert_string_type(self, value, name):
        """Convert/check value type."""
        if isinstance(value, str):
            if _disallowed(value, name):
                raise ValueError("Control characters not allowed in headers")
            return value
        raise AssertionError("Header names/values must be"
            " of type str (got {0})".format(repr(value)))

    def __len__(self) -> int:
        """Return the total number of headers, including duplicates."""
        return len(self._headers)

    def __setitem__(self, name: str, val: str) -> None:
        """Set the value of a header."""
        del self[name]
        self._headers.append(
            (self._convert_string_type(name, True), self._convert_string_type(val, False)))

    def __delitem__(self, name: str) -> None:
        """Delete all occurrences of a header, if present.

        Does *not* raise an exception if the header is missing.
        """
        name = self._convert_string_type(name.lower(), True)
        self._headers[:] = [kv for kv in self._headers if kv[0].lower() != name]

    def __getitem__(self, name: str) -> str | None:
        """Get the first header value for 'name'

        Return None if the header is missing instead of raising an exception.

        Note that if the header appeared multiple times, the first exactly which
        occurrence gets returned is undefined.  Use getall() to get all
        the values matching a header field name.
        """
        return self.get(name)

    def __contains__(self, name: str) -> bool:
        """Return true if the message contains the header."""
        return self.get(name) is not None


    def get_all(self, name: str) -> list[str]:
        """Return a list of all the values for the named field.

        These will be sorted in the order they appeared in the original header
        list or were added to this instance, and may contain duplicates.  Any
        fields deleted and re-inserted are always appended to the header list.
        If no fields exist with the given name, returns an empty list.
        """
        name = self._convert_string_type(name.lower(), True)
        return [kv[1] for kv in self._headers if kv[0].lower()==name]


    def get(self, name: str, default: Any = None) -> Any:
        """Get the first header value for 'name', or return 'default'"""
        name = self._convert_string_type(name.lower(), True)
        for k,v in self._headers:
            if k.lower()==name:
                return v
        return default


    def keys(self) -> list[str]:
        """Return a list of all the header field names.

        These will be sorted in the order they appeared in the original header
        list, or were added to this instance, and may contain duplicates.
        Any fields deleted and re-inserted are always appended to the header
        list.
        """
        return [k for k, v in self._headers]

    def values(self) -> list[str]:
        """Return a list of all header values.

        These will be sorted in the order they appeared in the original header
        list, or were added to this instance, and may contain duplicates.
        Any fields deleted and re-inserted are always appended to the header
        list.
        """
        return [v for k, v in self._headers]

    def items(self) -> list[tuple[str, str]]:
        """Get all the header fields and values.

        These will be sorted in the order they were in the original header
        list, or were added to this instance, and may contain duplicates.
        Any fields deleted and re-inserted are always appended to the header
        list.
        """
        return self._headers[:]

    def __repr__(self) -> str:
        return "%s(%r)" % (self.__class__.__name__, self._headers)

    def __str__(self) -> str:
        """str() returns the formatted headers, complete with end line,
        suitable for direct HTTP transmission."""
        text = ""
        for k, v in self._headers:
            text += k + ": " + v + "\r\n"
        return text + "\r\n"

    def __bytes__(self) -> bytes:
        return str(self).encode('iso-8859-1')

    def setdefault(self, name: str, value: str) -> str:
        """Return first matching header value for 'name', or 'value'

        If there is no header named 'name', add a new header with name 'name'
        and value 'value'."""
        result = self.get(name)
        if result is None:
            self._headers.append((self._convert_string_type(name, True),
                self._convert_string_type(value, False)))
            return value
        else:
            return result

    def add_header(self, _name: str, _value: Any, **_params: Any) -> None:
        """Extended header setting.

        _name is the header field to add.  keyword arguments can be used to set
        additional parameters for the header field, with underscores converted
        to dashes.  Normally the parameter will be added as key="value" unless
        value is None, in which case only the key will be added.

        Example:

        h.add_header('content-disposition', 'attachment', filename='bud.gif')

        Note that unlike the corresponding 'email.message' method, this does
        *not* handle '(charset, language, value)' tuples: all values must be
        strings or None.
        """
        parts = []
        if _value is not None:
            _value = self._convert_string_type(_value, False)
            parts.append(_value)
        for k, v in _params.items():
            k = self._convert_string_type(k, True)
            if v is None:
                parts.append(k.replace('_', '-'))
            else:
                v = self._convert_string_type(v, False)
                parts.append(_formatparam(k.replace('_', '-'), v))
        self._headers.append((self._convert_string_type(_name, True), "; ".join(parts)))
