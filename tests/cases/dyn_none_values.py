# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Calls that give nothing, several in one place, as values
class B:
    def bench(self):
        raise NotImplementedError

    def verify(self, r):
        raise NotImplementedError

    def loop(self, n):
        for _ in range(n):
            if not self.verify(self.bench()):
                return False
        return True


class S(B):
    def verify(self, r):
        print("v", r)

    def bench(self):
        print("b")


class T(S):
    def go(self, xs):
        for x in xs:
            if self.verify(super().bench()) or self.verify(self.bench()):
                return 1
        return self.verify(super().bench()), self.verify(super().bench()), [super().verify(*xs), super().verify(*xs)]


print(S().loop(2), T().go([1]))


def show(x):
    print("s", x)


class U(T):
    def many(self, k):
        a = super().bench()
        b = super().bench()
        if k and not super().verify(super().bench()):
            a = [super().verify(i) for i in range(k)]
        while k and super().verify(show(show(k))) is None:
            k -= 1
        return a, b, super().bench() or show(show(1)) or self.verify(super().bench())


print(U().many(2), U().many(0))
