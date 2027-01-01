# SPDX-License-Identifier: MIT
# snakehead: mode=python
class P:
    def near(self, other: P) -> bool:
        return other is self


class Q:
    pass


p = P()
q = Q()
p.near(q)
