# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A TypeVar for the hints of others, which read it nowhere else."""
from typing import TypeVar

T = TypeVar("T")


def same(x: T) -> T:
    return x
