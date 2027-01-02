# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The size expandtabs() takes is a C int, which its OverflowError says."""


def expanded(s, size):
    try:
        return s.expandtabs(size)
    except (OverflowError, TypeError) as e:
        return type(e).__name__, str(e)


for text in ("a\tb", b"a\tb", bytearray(b"a\tb")):
    for size in (2**70, -(2**70), 2**40, -5, 3, True, "a", None):
        print(expanded(text, size))
