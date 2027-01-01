# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The flow of types leaves an Any what dynamic code must find as one: a field that hasattr() names, a
function that is called as a value of no known type, a field that is read before it is set."""


class Sheets:
    def __init__(self, parts, early=False):
        self.parts = parts
        self.names = []
        if early:
            self.get("A")
        self.cache = {}
        self.get("B")

    def get(self, k):
        if k not in self.cache:
            self.cache[k] = self.parts[k]
        return self.cache[k]


def grow(xs):
    def key(x):
        if len(xs) < 6:
            xs.append(100)
        return -x

    return key


def plain(xs):
    def key(x):
        return x

    return key


def main():
    t = Sheets({"A": "a", "B": "b"})
    print(t.get("A"), t.cache, hasattr(t, "cache"), hasattr(t, "other"))
    try:
        Sheets({"A": "a", "B": "b"}, True)
    except AttributeError as e:
        print(e)
    for make in [grow, plain]:
        xs = [3, 1, 2]
        try:
            xs.sort(key=make(xs))
            print("sorted", xs)
        except ValueError as e:
            print(e, xs)


main()
