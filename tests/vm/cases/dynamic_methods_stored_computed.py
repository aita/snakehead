# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""setattr() with a name made as the program runs: it may be any method's."""


class A:
    def run(self):
        return "run"

    def walk(self):
        return "walk"

    def go(self):
        return self.run(), self.walk()


def put(o, n):
    setattr(o, n + "k", lambda: "put")


a = A()
print(a.go())
put(a, "wal")
print(a.go(), a.walk())
