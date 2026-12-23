"""sys: platform, float_info, version_info and exit as a value."""

import sys
from collections.abc import Callable


def leave(how: Callable[[int | str | None], None]) -> None:
    how(3)


def main() -> None:
    print(sys.platform in ("linux", "darwin", "win32", "emscripten"), sys.byteorder, sys.maxunicode, sys.getdefaultencoding())
    print(sys.float_info.epsilon, sys.float_info.max, sys.float_info.min, sys.float_info.dig, sys.float_info.mant_dig)
    print(sys.float_info)
    if sys.version_info >= (3, 11):
        print("new", sys.version_info.major, sys.version_info[1], sys.version_info < (3, 0))
    if sys.platform == "win32":
        print("windows"[:0], end="")
    try:
        leave(sys.exit)
    except SystemExit as e:
        print("exit", e.code)
    sys.exit(0)


main()
