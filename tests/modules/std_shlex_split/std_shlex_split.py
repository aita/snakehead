# SPDX-License-Identifier: MIT
"""shlex.split() of every short text of the characters it looks at, and of some long ones."""

import itertools
import shlex
import zlib


def shown(s: str, comments: bool, posix: bool) -> str:
    try:
        return repr(shlex.split(s, comments, posix))
    except ValueError as e:
        return str(e)


def main() -> None:
    for size in range(6):
        seen = 0
        for cs in itertools.product("a '\"\\#\n", repeat=size):
            s = "".join(cs)
            seen = zlib.crc32(
                f"{s!r} {shown(s, False, True)} {shown(s, True, True)}".encode(), seen
            )
        print(size, seen)
    for s in (
        "",
        "a",
        "ls -l 'a b' \"c d\" e\\ f --name=value",
        '日本 \'語 é\'\\ü\t"ñ\\"ñ"',
        "x\r\ny #z\nw",
        "''",
        'a""b \'\' ""',
        "a\x0bb\x0cc\u00a0d",
        '"a\\b\\\\c\\$"',
        "a#b c",
        "\\\n",
        "x" * 5000 + " 'y" + "y" * 5000 + "'",
    ):
        for comments in (False, True):
            for posix in (True, False):
                got = shown(s, comments, posix)
                print(got if len(got) < 200 else str(zlib.crc32(got.encode())))


main()
