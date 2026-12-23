# error: 7:12: next() of a generator expression is not supported in a module of dynamic code yet: write a for loop with a break
# SPDX-License-Identifier: MIT
# snakehead: dynamic
from typing import Any

xs: Any = [1, 2]
print(next((x for x in xs if x > 1), 0))
