# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Private names of another module, imported by dynamic code: as in CPython."""
from dynprivate_lib import Table, _Kept, _limit, _twice, shown

table: Table = {"a": [_twice(_limit)]}
print(table, _Kept(3).value, shown(table))
