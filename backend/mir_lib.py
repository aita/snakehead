# SPDX-License-Identifier: MIT
"""What of the JIT the VM holds, compiled by Snakehead: backend/vm/build.py. `shim.cpp` calls it."""

from __future__ import annotations

import sys

from snkpy.unit import Session

session = Session()


def open_image(data: list[int], signatures: list[int]) -> int:
    """`signatures`: natives.sig's text."""
    return session.open(bytes(data), bytes(signatures).decode())


def note(image: int, notes: list[int]) -> None:
    session.note(image, notes)


def compile_loop(image: int, name: list[int], head: int, held: list[int], fail: int, every: int, registers: int, lose: int, layout: int, seen: list[int]) -> list[int]:
    return session.compile(image, bytes(name).decode("utf-8", "surrogateescape"), head, held, fail, every, registers, lose & 1 != 0, layout, seen + ([-1, 1] if lose & 2 else []))


def said() -> list[int]:
    """Why the last loop was not taken."""
    return list(session.said.encode())


if len(sys.argv) > 5:  # (never so in the VM; without a use the functions would not be compiled)
    note(0, [])
    print(open_image([], []), compile_loop(0, [], 0, [], 0, 1, 99, 0, 0, []), said())
