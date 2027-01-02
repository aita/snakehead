# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What is read through such an attribute is the object that was stored, a bool stays a bool, and a class below its class has it."""


class N:
    def __init__(self, nxt):
        self.nxt = nxt
        self.flag = False
        self.cnt = 1


class NN(N):
    pass


class H:
    def __init__(self, a):
        self.a = a


def f(h, v):
    o = h.a
    o.nxt = v
    r = o.nxt
    o.flag = True
    o.cnt = o.flag
    return r is v, o.flag is True, o.cnt, r


n = N(None)
hs = [H(N(None)), H(1), H("s"), H(NN(n))]
for h in hs:
    for v in (n, None, NN(n)):
        try:
            a, b, c, r = f(h, v)
            print(a, b, c, type(r).__name__)
        except AttributeError as e:
            print(e)
