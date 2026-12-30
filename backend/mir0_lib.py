# SPDX-License-Identifier: MIT
"""What the VM links in: the compiler's functions, reached so that they are compiled."""

from __future__ import annotations

from step0.bbv import close_unit, enter_unit, open_unit, reach_edge
from step0.unit import compile_unit, explain


def main() -> None:
    none: list[int] = []
    if len(compile_unit(none, none, 0, 0, False, 0, -1, 1, 0)) > 0:
        print(explain(none, none, 0, 0, False))
    if open_unit(0, none, none, 0, none, none, none, 1, -1, False, False, none):
        print(len(enter_unit(0, 0, none)), len(reach_edge(0, 0, none)), len(close_unit(0)))


if __name__ == "__main__":
    main()
