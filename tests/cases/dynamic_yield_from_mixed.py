# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""`yield from` in a module whose types are otherwise inferred: what is sent goes on."""


def gen():
    try:
        x = yield 1
        x = yield x + 1
    finally:
        print("fin")


class W:
    def __init__(self, g):
        self.g = g
        self.mix = 1
        self.mix = "s"

    def __iter__(self):
        yield from self.g

    def run(self):
        yield from self.g
        yield self.mix


g = W(gen()).run()
print(next(g), g.send(5))
g.close()
print("after")
for x in W([1, 2]):
    print(x)
for x in W("ab").run():
    print(x)
