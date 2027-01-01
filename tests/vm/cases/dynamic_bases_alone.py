# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A mixin alone, whose super() has no such method."""
class M:
    def go(self, x):
        return "M" + super().go(x)


class Base:
    name = "base"

    def go(self, x):
        return "B%d" % x


class D(M, Base):
    pass


print(D().go(1))
for f in [lambda: M().go(1)]:
    try:
        f()
    except AttributeError as e:
        print(e)
