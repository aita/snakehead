# snakehead: mode=python
"""A key's __eq__ is called only of a key with the same hash: one that reads o.n is safe beside a str."""


class P:
    def __init__(self, n):
        self.n = n

    def __hash__(self):
        return self.n

    def __eq__(self, o):
        print("eq", self.n)
        return self.n == o.n


d = {"a": 1, P(1): 2, 7: 3}
print(d["a"], d[P(1)], d[7], "b" in d, P(2) in d, 1.5 in d)
d["c"] = 4
s = {"a", P(1), 7}
print("a" in s, P(1) in s, 9 in s, len(s), len(d))
try:
    print(1 in d)
except AttributeError as e:
    print(e)
