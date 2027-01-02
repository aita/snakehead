# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""PrettyPrinter with format() overridden and not, at several widths and depths; and `in`, str(), repr() and f-strings of
values of no known type."""

import pprint


class Loud(pprint.PrettyPrinter):
    def format(self, object, context, maxlevels, level):
        if isinstance(object, str):
            return object.upper(), True, False
        return pprint.PrettyPrinter.format(self, object, context, maxlevels, level)


class Other(pprint.PrettyPrinter):
    pass


data = {"b": [1, 2.5, None, True, ("x",), (), [], {}], "a": {3: "z", 1: "y", "k": b"q"}, 7: {1.5: 2, 0.5: 3}, "s": {3, 1, 2}}
loop = [1, 2]
loop.append(loop)
for p in (pprint.PrettyPrinter(), pprint.PrettyPrinter(width=20), pprint.PrettyPrinter(depth=1), pprint.PrettyPrinter(underscore_numbers=True), Loud(), Loud(width=30), Other(width=40, compact=True)):
    print(p.pformat(data), p.pformat([10**6] * 12), p.isreadable(data), p.isrecursive(loop), p.isreadable(loop))
print(pprint.saferepr({2: 1, 1: 2}), pprint.pformat({"b": 1, "a": 2}, sort_dicts=False), pprint.pformat({True: 1, 0: 2, None: 3}))
print(pprint.PrettyPrinter()._safe_repr([1, "a", ("b",)], {}, None, 0))
x = {1: 2}
print("k" in x, 1 in x, 1 not in x, "a" in "abc", 2 in [1, 2], (1, 2) not in {(1, 2)}, 3 in range(4))
def bad(x, c):
    return x in c


def bad_not(x, c):
    return x not in c


for f, a, c in ((bad, 1, 5), (bad, [], {}), (bad, 1, "a"), (bad_not, 1, None), (bad_not, [], {1}), (bad, 1, [1]), (bad_not, 1, {1: 2})):
    try:
        print(f(a, c))
    except TypeError as e:
        print(e)
print(str(5), repr("a'b"), f"{x}{'s'}{5}{None}{1.5}", str(2**70), f"{2**70}", f"{True}", repr(False), str(None))

p = pprint.PrettyPrinter()
print(p.pformat([1, "a"]), p.isreadable([1]))
p.format = lambda object, context, maxlevels, level: ("X" if level else "XX", True, False)
print(p.pformat([1, "a"]), p.isreadable([1]), p._safe_repr([1, "a"], {}, None, 0))
