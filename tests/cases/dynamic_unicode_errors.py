# SPDX-License-Identifier: MIT
# snakehead: mode=python
# The text of a UnicodeError and an OSError that the program makes itself.
import sys
import traceback

for a, b in [
    (0, 1),
    (1, 2),
    (2, 3),
    (0, 2),
    (1, 1),
    (-3, 1),
    (5, 6),
    (0, 9),
    (9, 3),
    (True, 2),
]:
    print(
        UnicodeDecodeError("ascii", b"a\xe9b", a, b, "bad"),
        "|",
        UnicodeEncodeError("x", "a\xe9\U0001f600", a, b, "bad"),
    )
    print(UnicodeTranslateError("a\u4e00\n", a, b, "bad"))


def show(e):
    print(str(e), repr(e), f"{e}", [str(e)])
    print("".join(traceback.format_exception_only(e)), end="")


show(UnicodeDecodeError("utf-8", b"abc", 1, 2, "invalid"))
show(UnicodeEncodeError("ascii", "abc", 0, 3, "why"))
show(UnicodeTranslateError("abc", 0, 3, "why"))
show(OSError(2, "No such file", "a"))
show(OSError(99999, "strange"))
show(OSError("one"))
if sys.platform != "win32":  # (docs/differences.md: a winerror of None)
    show(OSError(2, "No such file", "a", None, "b"))
for f in [
    lambda: b"a\xff".decode("ascii"),
    lambda: "a\xe9".encode("ascii"),
    lambda: b"\xe9\xe9".decode("utf-8"),
]:
    try:
        f()
    except UnicodeError as e:
        print(e, type(e).__name__)
