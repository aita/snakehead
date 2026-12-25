# SPDX-License-Identifier: MIT
"""A thread pool in one module, whose Futures another takes: which Future a module's import of the name alone means is
the program's to say (compiler/ocaml/src/semantic/pools.ml)."""
from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor

from collected import Collected


def square(n: int) -> int:
    return n * n


def main() -> None:
    got = Collected()
    with ThreadPoolExecutor(2) as ex:
        for i in range(5):
            got.add(ex.submit(square, i))
    print(got.total())


if __name__ == "__main__":
    main()
