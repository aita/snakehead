# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""urllib.parse for dynamic code (compiler/ocaml/src/syntax/twins.ml): urlencode() of any mapping or sequence of pairs, and
urlunparse() and urlunsplit() of any sequence. CPython 3.14's Lib/urllib/parse.py. Copyright (c) 2001 Python Software Foundation; All
Rights Reserved. Used under the PSF License Agreement (stdlib/LICENSE-CPYTHON in this repository).
"""

from urllib.parse import ParseResult, SplitResult, quote_from_bytes, quote_plus


def _quoted(x, safe, encoding, errors, quote_via):
    if isinstance(x, bytes):
        return quote_from_bytes(x, safe).replace("%20", "+") if quote_via is None else quote_via(x, safe)
    if quote_via is None:
        return quote_plus(x if isinstance(x, str) else str(x), safe, encoding, errors)
    if isinstance(x, str):
        return quote_via(x, safe, encoding, errors)
    return quote_via(str(x), safe, encoding, errors)


def urlencode(query, doseq=False, safe="", encoding=None, errors=None, quote_via=None):
    """Encode a dict or sequence of two-element tuples into a URL query string."""
    if hasattr(query, "items"):
        query = query.items()
    elif len(query) and not isinstance(query[0], tuple):
        raise TypeError("not a valid non-string sequence or mapping object")
    out = []
    for k, v in query:
        k = _quoted(k, safe, encoding, errors, quote_via)
        if not doseq or isinstance(v, (bytes, str)):
            out.append(k + "=" + _quoted(v, safe, encoding, errors, quote_via))
            continue
        try:
            len(v)
        except TypeError:
            out.append(k + "=" + _quoted(v, safe, encoding, errors, quote_via))
        else:
            for elt in v:
                out.append(k + "=" + _quoted(elt, safe, encoding, errors, quote_via))
    return "&".join(out)


def urlunparse(components):
    """Put a parsed URL back together again."""
    scheme, netloc, url, params, query, fragment, _ = (*components, None)  # (_coerce_args gives a seventh, which CPython's errors count)
    return ParseResult(scheme, netloc, url, params, query, fragment).geturl()


def urlunsplit(components):
    """Combine the elements of a tuple as returned by urlsplit() into a complete URL as a string."""
    scheme, netloc, url, query, fragment, _ = (*components, None)
    return SplitResult(scheme, netloc, url, query, fragment).geturl()
