# SPDX-License-Identifier: MIT
"""fnmatch of every short pattern of these pieces against every short name."""

import fnmatch
import itertools

names = ["".join(p) for n in range(5) for p in itertools.product("ab.", repeat=n)]
total = 0
for n in range(5):
    for p in itertools.product(["*", "?", "a", "[ab]", "[!a]", "."], repeat=n):
        pattern = "".join(p)
        found = fnmatch.filter(names, pattern)
        places = sum([len(x) * i for i, x in enumerate(found)])
        total = (total * 31 + len(found) + places) % 1000000007
        assert all([fnmatch.fnmatchcase(x, pattern) for x in found])
    print(n, total)
