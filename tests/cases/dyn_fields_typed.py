# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An error in one class (loop and ok, which a base only raises in) leaves the fields of the others typed: the golden files
# have `double x` and `list<Body*> bodies`
class Body:
    def __init__(self, x, m):
        self.x = x
        self.m = m


class Sys:
    def __init__(self):
        self.bodies = [Body(0.0, 1.0), Body(1.5, 2.0)]

    def adv(self, dt):
        for i in range(0, len(self.bodies)):
            a = self.bodies[i]
            a.x = a.x + dt * a.m


class Base:
    def ok(self, r):
        raise NotImplementedError

    def loop(self, n):
        raise NotImplementedError


class NB(Base):
    def loop(self, n):
        s = Sys()
        for _ in range(n):
            s.adv(0.5)
        return self._ok(s.bodies[1].x, n)

    def _ok(self, r, n):
        return n != 1 and r != 0.0


print(NB().loop(3))
