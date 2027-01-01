# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What dynprivate imports: private names, and a name of a type that hints read."""
from typing import Dict, List

Table = Dict[str, List[int]]
_limit = 21


def _twice(x):
    return x * 2


class _Kept:
    def __init__(self, value):
        self.value = value


def shown(t):
    return ", ".join(f"{k}={v}" for k, v in t.items())
