# SPDX-License-Identifier: MIT
# snakehead: mode=python
# mypy: ignore-errors
# Comments that mypy reads are comments in dynamic code.
import os  # type: ignore
xs = []  # type: list[int]
def f(a):  # type: ignore[no-untyped-def]
    # type: (int) -> int
    return a + 1  # type: ignore
for x in [1, 2]:  # type: int
    xs.append(f(x))
print(xs, "# type: ignore")
