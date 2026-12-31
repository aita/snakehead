# SPDX-License-Identifier: MIT
"""itertools' permutations and combinations of every length, and tuples made of lists."""

import itertools

for n in range(6):
    pool = [i * i for i in range(n)]
    for r in range(n + 2):
        ps = list(itertools.permutations(pool, r))
        cs = list(itertools.combinations(pool, r))
        ws = list(itertools.combinations_with_replacement(pool, min(r, 3)))
        print(ps == sorted(ps), sum([p[0] * k for k, p in enumerate(ps) if p]))
        print(n, r, len(ps), len(cs), len(ws), ps[:3], ps[-2:], cs[-1:], ws[-1:])
        print(
            ps == sorted(ps),
            len(set(ps)) == len(ps),
        )
print(list(itertools.permutations("abc")), len(list(itertools.permutations(range(7)))))
