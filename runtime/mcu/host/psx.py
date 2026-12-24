# SPDX-License-Identifier: MIT
"""The host API psx (psx.hpp) under CPython: nothing is drawn."""


def start() -> None: ...


def begin(color: int) -> None: ...


def flip() -> None: ...


def triangle(x0: int, y0: int, x1: int, y1: int, x2: int, y2: int, color: int) -> None: ...


def shaded(x0: int, y0: int, c0: int, x1: int, y1: int, c1: int, x2: int, y2: int, c2: int) -> None: ...


def rect(x: int, y: int, w: int, h: int, color: int) -> None: ...
