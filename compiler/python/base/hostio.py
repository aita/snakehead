# SPDX-License-Identifier: MIT
"""Reading and writing files under CPython: the same two functions as hostio.hpp, which the compiled
program calls (hostio.pyi). Written before the subset had open()."""


def read_text(path: str) -> str:
    with open(path, encoding="utf-8", newline="") as f:
        return f.read()


def write_text(path: str, text: str) -> None:
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(text)
