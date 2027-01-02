# SPDX-License-Identifier: MIT
# snakehead: mode=python
class K:
    def __init__(self, v):
        self.v = v

    def __hash__(self):
        if self.v == 9:
            raise ValueError("no hash")
        return self.v % 3

    def __eq__(self, o):
        print("eq", self.v, o.v)
        return self.v == o.v


def keys(xs):
    return set(K(x) for x in xs)


def mixed(xs):
    return {x for x in xs}


def nested(xs):
    return {frozenset(y + 1 for y in x) for x in xs}


print(sorted(k.v for k in keys([1, 2, 4, 1, 5])))
try:
    keys([1, 9, 2])
except ValueError as e:
    print("error", e)
for xs in ([3, 1, 2, 3, 1.0, True], ["b", "a", "b"], [(1, 2), (1, 2)], range(40), []):
    s = mixed(xs)
    s.add(77)
    print(len(s), 77 in s, sorted(map(str, s)))
try:
    mixed([1, [2]])
except TypeError as e:
    print(e)
print(sorted(sorted(x) for x in nested([[1, 2], (2, 1), {5}])))
print({x * 7 % 32 for x in range(20)})
