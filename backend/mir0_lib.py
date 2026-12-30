# SPDX-License-Identifier: MIT
"""What the VM links in: the compiler's two functions, reached so that they are compiled."""

from __future__ import annotations

from step0.unit import compile_unit, explain


def main() -> None:
    none: list[int] = []
    if len(compile_unit(none, none, 0, 0, False, 0, -1, 1, False)) > 0:
        print(explain(none, none, 0, 0, False))


if __name__ == "__main__":
    main()
