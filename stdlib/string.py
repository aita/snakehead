"""string: the constants (CPython 3.14's values). Template comes later."""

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
