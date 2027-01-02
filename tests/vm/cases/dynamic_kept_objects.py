# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Objects a __repr__, a __hash__ or an __eq__ keeps, given to functions that take an Any.
KEPT = []


class K:
    def __init__(self, n):
        self.n = n

    def __repr__(self):
        KEPT.append(self)
        return "K" + str(self.n)


class H:
    def __init__(self, n):
        self.n = n

    def __hash__(self):
        KEPT.append(self)
        return self.n

    def __eq__(self, o):
        KEPT.append(self)
        KEPT.append(o)
        return self.n == o.n


def pr(o):
    print(o)


def fmt(o):
    return f"{o}"


def look(o, s):
    return o in s


def same(o, p):
    return o == p


def use(n):
    pr(K(n))
    fmt(K(n + 1))
    look(H(n + 2), {H(50): 1})
    look(H(n + 3), [H(51)])
    same(H(n + 4), H(n + 5))


def burn(n):
    k = K(n * 1000)
    return k.n if n == 0 else burn(n - 1) + k.n


def main():
    for i in range(3):
        use(i * 10)
        burn(20)
    print([k.n for k in KEPT])


main()
