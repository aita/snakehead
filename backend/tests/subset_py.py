# SPDX-License-Identifier: MIT
"""`snkpy` in one program of Snakehead's subset, as subset_main.py is for `snkbe`: `snakehead check tests/subset_py.py`
with `snkbe/` and `snkpy/` beside the file. It takes a file, an image, and the name of a function in it."""

from __future__ import annotations

import sys

from snkbe.expand import ERASE, EXPAND
from snkbe.passes import run_passes
from snkbe.printer import show_module
from snkbe.ranges import RANGES
from snkbe.simplify import SIMPLIFY
from snkbe.table import core_table
from snkbe.thread import THREAD
from snkpy.front import translate
from snkpy.image import read_image
from snkpy.ops import extend


def main() -> None:
    table = core_table()
    extend(table)
    with open(sys.argv[1], "rb") as f:
        image = read_image(f.read())
    module = translate(image, table, [sys.argv[2]], True)
    print(show_module(module, table), end="")
    run_passes(module, table, [EXPAND, ERASE, THREAD, SIMPLIFY, RANGES, SIMPLIFY], True)
    print(show_module(module, table), end="")


main()
