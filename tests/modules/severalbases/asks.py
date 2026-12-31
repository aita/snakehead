# SPDX-License-Identifier: MIT
"""Typed code that asks about dynamic code's classes with several bases."""
import shapes


def by_module(x: object) -> bool:
    return isinstance(x, shapes.B)


def in_function(x: object) -> bool:
    from shapes import B
    return isinstance(x, B)
