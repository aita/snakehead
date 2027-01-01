# snakehead: mode=python
# SPDX-License-Identifier: MIT
# int-size: 64 32
"""Every value dynamic code can hash has a hash that an int of the size holds, equal where the values are."""


class C:
    def __init__(self, n):
        self.n = n

    def m(self):
        return self.n


def twin(a, b):
    print(hash(a) == hash(b), len({a, b}), {a: 1}.get(b))


def main():
    c, d = C(1), C(1)
    twin(c.m, c.m)
    twin(c.m, d.m)
    twin(c, d)
    twin(C, C)
    twin(main, main)
    twin(1, 1.0)
    twin(0.1, 0.1)
    twin("some text", "some " + "text")
    twin(b"bytes", b"by" + b"tes")
    twin((1, "a", 2.5, None), (1.0, "a", 2.5, None))
    twin(frozenset([1, "b"]), frozenset(["b", 1]))
    twin(range(5), range(0, 5, 1))
    twin(None, None)
    twin(float("inf"), float("inf"))
    some = {None, 1, "a"}
    some.add(None)
    print(None in some, len(some), len(some - {None}), len(some | {None, 2}), {None: 1, 2: 3}[None])
    some.discard(None)
    print(None in some, len(some))


main()
