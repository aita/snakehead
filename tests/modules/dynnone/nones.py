# SPDX-License-Identifier: MIT
"""A typed module's dict whose values are None, an ordered set (dynnone.py)."""


def table() -> dict[str, None]:
    return {"a": None, "b": None}


def count(t: dict[str, None]) -> int:
    return len(t)
