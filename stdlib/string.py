"""string: the constants (CPython 3.14's values) and capwords(). Template comes later."""

from typing import Final

whitespace: Final = " \t\n\r\x0b\x0c"
ascii_lowercase: Final = "abcdefghijklmnopqrstuvwxyz"
ascii_uppercase: Final = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
ascii_letters: Final = ascii_lowercase + ascii_uppercase
digits: Final = "0123456789"
hexdigits: Final = digits + "abcdef" + "ABCDEF"
octdigits: Final = "01234567"
punctuation: Final = r"""!"#$%&'()*+,-./:;<=>?@[\]^_`{|}~"""
printable: Final = digits + ascii_letters + punctuation + whitespace


def capwords(s: str, sep: str | None = None) -> str:
    """s split by sep (by runs of whitespace when it is None), each word capitalized, joined by
    sep (a space when it is None or empty)."""
    words = s.split() if sep is None else s.split(sep)
    joiner = " " if sep is None or sep == "" else sep
    return joiner.join([w.capitalize() for w in words])
