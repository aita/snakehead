# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
class Node:
    def __init__(self, v, nxt=None):
        self.v = v
        self.nxt = nxt
def last(n):
    while n.nxt is not None:
        n = n.nxt
    return n.v
def find(n, v):
    while n is not None:
        if n.v == v:
            return n
        n = n.nxt
    return None
def tryit(f):
    try:
        return f()
    except (AttributeError, TypeError) as e:
        return type(e).__name__ + ": " + str(e)
chain = Node(1, Node("a", Node(2.5, Node(None))))
print(last(chain), find(chain, "a").nxt.v, find(chain, 9), find(chain, None).v, tryit(lambda: find(chain, 9).v), tryit(lambda: last(None)), tryit(lambda: find(chain, 2.5).nxt.nxt.v), tryit(lambda: chain.v + chain.nxt.v), tryit(lambda: None + 1), tryit(lambda: len(find(chain, 9))))
def maybe(k):
    if k > 0:
        return k
def use(k):
    r = maybe(k)
    return r + 1 if r is not None else "nothing"
print(use(1), use(0), [maybe(k) for k in [-1, 2]], maybe(1.5), (maybe(0) or "dflt"), (maybe(3) or "dflt"))
