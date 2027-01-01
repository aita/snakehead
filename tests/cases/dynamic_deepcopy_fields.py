# SPDX-License-Identifier: MIT
# snakehead: mode=python
# copy.deepcopy of objects whose fields hold containers of one type each, which the program's flow of types knows.
import copy


class K:
    def __init__(self, a):
        self.a = a


class T:
    def __init__(self):
        self.ints = {"a": 1}
        self.lists = {"a": [1]}
        self.objects = {"a": K(1)}
        self.inner = [{"a": K(2)}]
        self.pair = (1, {"b": [2]})
        self.some = {1, 2}
        self.plain = [1, 2]


def main(how):
    a = T()
    b = how(a)
    b.lists["a"].append("s")
    b.objects["a"].a = 2.5
    b.ints["c"] = None
    print(a.ints, a.lists, a.objects["a"].a, a.inner[0]["a"].a, a.pair, a.some, a.plain)
    print(b.ints, b.lists, b.objects["a"].a, b.inner[0]["a"].a, b.pair, b.some, b.plain)
    print(a.lists is b.lists, len(b.ints), sorted(b.ints))


mixed = [1, "a", None]
main(copy.deepcopy)
print(copy.deepcopy(T()).objects["a"].a)
