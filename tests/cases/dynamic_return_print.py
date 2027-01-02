# snakehead: mode=python
"""return print(a, b): None, whatever the values printed are."""


class S:
    def __setitem__(self, k, v): return print("s", k)
    def __delitem__(self, k): return print(k, "deleted", k)
    def say(self, k): return print("say", k, sep=": ")


class T:
    def __str__(self): return "T!"
    def __repr__(self): return "T?"


def f(k): return print("f", k)


def g(k):
    x = print("g", k, T())
    if k: return print("g", k, T())
    return x, [print(k, k)], x is None


s = S()
for k in [1, "a", T(), [T(), 2]]:
    s[k] = k
    del s[k]
    print(s.say(k), f(k), s.__setitem__(k, k))
print(g(1), g(T()), g(0))
