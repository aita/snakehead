# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""`list[Any] | None` and `dict[str, Any] | None` whose items have no type found: the fields stay what is written."""
from typing import Any


class Row:
    def __init__(self) -> None:
        self.names: list[Any] | None = None
        self.table: dict[str, Any] | None = None

    def fill(self, n):
        self.names = list([(i, None) for i in range(n)])
        self.table = dict([("k" + str(i), None) for i in range(n)])
        return self


r = Row().fill(3)
print(len(r.names), r.names[0], r.names[1:])
print(len(r.table), r.table["k1"], sorted(r.table))
r.names.append("x")
print(r.names)
try:
    print(len(Row().names))
except TypeError as e:
    print(e)
