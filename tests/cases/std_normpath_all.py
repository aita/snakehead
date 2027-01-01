# SPDX-License-Identifier: MIT
"""os.path.normpath() of every path of up to seven of these pieces, and ISO dates with a character that is no digit."""

import itertools
import posixpath
import zlib
from datetime import datetime

pieces = ["/", "a", "..", ".", "bc", "é"]
total = 0
for n in range(7):
    text = ""
    for p in itertools.product([0, 1, 2, 3, 4, 5], repeat=n):
        text += posixpath.normpath("".join([pieces[i] for i in p])) + "|"
    total = zlib.crc32(text.encode(), total)
    print(n, total)
for path in (
    "",
    "//",
    "///",
    "//a",
    "///a//",
    "../..",
    "../../a/../..",
    "a/../..",
    "/..",
    "/../a",
    "..a/..",
    "a/b/../../..",
    "./",
):
    print(repr(posixpath.normpath(path)))
good = "2024-05-17T12:30:05.123456"
bad = 0
for i in range(len(good)):
    for c in "x/:é٣":
        try:
            datetime.fromisoformat(good[:i] + c + good[i + 1 :])
        except ValueError:
            bad += 1
print(bad)
for text in (
    "2024-05-17",
    "20240517T123005",
    "2024-W20-5T12",
    "2024-05-17T12:30:05.1",
    "2024-05-17T12:30:05,123456789",
    "2024-05-17é12:30",
):
    print(datetime.fromisoformat(text))
