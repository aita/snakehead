# SPDX-License-Identifier: MIT
"""A typed class that a module in python mode names in a hint alone."""
from dataclasses import dataclass


@dataclass
class Point:
    x: int
    y: int = 0
