# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A method whose overrides give an object where another gives an object or None.
class Task:
    def __init__(self, n):
        self.n = n
        self.link = None

    def fn(self, p):
        raise NotImplementedError

    def run(self):
        return self.fn(self.n)

    def me(self):
        return self


class A(Task):
    def fn(self, p):
        if p == 1:
            return self.me()
        return self.link


class B(Task):
    def fn(self, p):
        return self.me()


ts = [A(1), B(2), A(3)]
ts[0].link = ts[1]
t = ts[0]
n = 0
while t is not None and n < 5:
    t = t.run()
    n += 1
print(n, t is None, [x.run() is x for x in ts])
