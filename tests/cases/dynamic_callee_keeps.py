# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Calls on values of no known type where the callee lets go of the last other reference to what it was
called with (the receiver, the function value and its closure, an argument), then makes garbage, so
that collections run below the call, and then uses it: the callee's own roots keep it."""

box = {}


def churn(n):
    t = 0
    for i in range(n):
        xs = [i, str(i), [i]]
        t = t + len(xs)
    return t


def pick(v):
    return v


class Node:
    def __init__(self, name):
        self.name = name + "!"
        self.items = [name, [name]]

    def alone(self):
        box.clear()
        churn(40)
        return self.name + str(self.items)

    def swap(self, other):
        box.clear()
        churn(40)
        self.items = [other, other.name]
        churn(40)
        return self.name + str(len(self.items)) + other.name

    def many(self, first, *rest, last="z", **more):
        box.clear()
        churn(40)
        return [self.name, first.name, [r.name for r in rest], last, sorted(more), [more[k].name for k in sorted(more)]]

    def defaulted(self, a, b=None, c="c"):
        box.clear()
        churn(40)
        return [self.name, a.name, b, c]

    def __call__(self, x):
        box.clear()
        churn(40)
        return self.name + x.name


def closure(name):
    words = [name + "?", [name]]
    node = Node(name)

    def run(x, y=5):
        box.clear()
        churn(40)
        return str(words) + node.name + x.name + str(y)

    return run


def keeper(name):
    node = Node(name)

    def run(*args, **kw):
        box.clear()
        churn(40)
        return node.name + "".join([a.name for a in args]) + "".join([kw[k].name for k in sorted(kw)])

    return run


class Holder:
    def __init__(self):
        self.f = None

    def drop(self, x):
        self.f = None
        churn(40)
        return x.name

    def fire(self):
        # the function in the field lets go of itself
        return pick(self).f(self, Node("arg"))


def lets_go(name):
    words = [name, name + name]

    def run(holder, x):
        holder.f = None
        churn(40)
        return str(words) + x.name

    return run


def armed(name):
    # (made here, so that no frame that is still running has the function: its holder's field alone)
    h = pick(Holder())
    h.f = lets_go(name)
    return h


def raises(name):
    node = Node(name)

    def run(x):
        box.clear()
        churn(40)
        raise ValueError(node.name + x.name)

    return run


def main():
    for r in range(3):
        box["n"] = Node("recv" + str(r))
        print(box["n"].alone())
        box["n"] = Node("recv" + str(r))
        print(box["n"].swap(Node("other" + str(r))))
        box["n"] = Node("args" + str(r))
        print(box["n"].many(Node("a"), Node("b"), Node("c"), last="L", k=Node("k"), j=Node("j")))
        box["n"] = Node("spread" + str(r))
        print(box["n"].many(*[Node("a"), Node("b")], **{"k": Node("k"), "j": Node("j")}))
        box["n"] = Node("dflt" + str(r))
        print(box["n"].defaulted(Node("a")))
        box["n"] = Node("dflt" + str(r))
        print(box["n"].defaulted(c="C" + str(r), a=Node("a")))
        box["n"] = Node("call" + str(r))
        print(box["n"](Node("x")))
        box["n"] = Node("bound" + str(r)).alone
        print(box["n"]())
        box["n"] = Node("bound" + str(r)).swap
        print(box["n"](Node("x")))
        box["n"] = closure("clo" + str(r))
        print(box["n"](Node("x")))
        box["n"] = closure("clo" + str(r))
        print(box["n"](y=[r], x=Node("x")))
        box["n"] = keeper("keep" + str(r))
        print(box["n"](Node("a"), Node("b"), k=Node("k")))
        box["n"] = keeper("keep" + str(r))
        print(box["n"](*[Node("a"), Node("b")], **{"k": Node("k")}))
        print(armed("fire" + str(r)).fire())
        h = armed("self" + str(r))
        print(h.f(h, Node("y")))
        print(h.drop(Node("z")))
        box["n"] = raises("up" + str(r))
        try:
            box["n"](Node("x"))
        except ValueError as e:
            churn(40)
            print(e)
    print(sorted([Node("b"), Node("a")], key=lambda n: (churn(20), n.name)[1])[0].name)
    print([v.name for v in map(lambda n: (churn(20), n)[1], [Node("p"), Node("q")])])


main()
