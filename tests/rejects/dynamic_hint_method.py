# error: 18:8: expected P, got Q
# SPDX-License-Identifier: MIT
# snakehead: dynamic



class P:
    def near(self, other: P) -> bool:
        return other is self


class Q:
    pass


p = P()
q = Q()
p.near(q)
