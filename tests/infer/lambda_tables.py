# SPDX-License-Identifier: MIT
"""Lambdas in a list or a dict that a name, a field or a class's body holds: the hint of what holds them says their types."""

OPS = {"add": lambda a, b: a + b, "sub": lambda a, b: a - b}


class Calc:
    TABLE = {"+": lambda a, b: a + b, "neg": lambda a, b: -(a * b)}

    def __init__(self):
        self.steps = [lambda x: x + 1, lambda x: x * 2]

    def run(self, op, a, b):
        return self.TABLE[op](a, b)

    def all(self, x):
        for step in self.steps:
            x = step(x)
        return x


def main():
    local = [lambda: 1, lambda: 2]
    print([f() for f in local])
    for name, f in OPS.items():
        print(name, f(3, 4))
    c = Calc()
    print(c.run("+", 1, 2), c.run("neg", 3, 4), c.all(5))


print(OPS["add"](1, 2), OPS["sub"](4, 2))
main()
