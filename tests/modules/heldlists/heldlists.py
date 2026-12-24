# SPDX-License-Identifier: MIT
"""Lists whose element type a dynamic module writes, read by typed code from an Any."""

from typing import Any

import holder


def show(x: Any) -> None:
    if isinstance(x, list):
        print("list", len(x))
        for v in x:
            if isinstance(v, int):
                print(v + 1)
            elif isinstance(v, str):
                print(v + "!")
    else:
        print("other")


def main() -> None:
    show(holder.ints())
    show(holder.strs())
    holder.grow(4)
    show(holder.ints())


main()
