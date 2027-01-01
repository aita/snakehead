# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An int or a float beside None, in the fields of objects, in lists and tuples, kept by closures and generators, and big
# ints among them where other threads allocate (docs/design/flow-types.md, 13).
import threading


class Node:
    def __init__(self, value, next=None):
        self.value = value
        self.next = next

    def total(self):
        t, n = 0, self
        while n is not None:
            if n.value is not None:
                t += n.value
            n = n.next
        return t


def half(x):
    if x is None:
        return None
    return x / 2 if x > 1 else x


def first_over(xs, least):
    for x in xs:
        if x > least:
            return x
    return None


def with_none(x):
    try:
        return x + 1
    except TypeError as e:
        return str(e)


def spread(x):
    try:
        a, *b = x
        return a, b
    except TypeError as e:
        return str(e)


def kind(x):
    if isinstance(x, int):
        return "int", x + 1
    if isinstance(x, float):
        return "float", x + 1
    return "none", x


def counter(step):
    n = 0

    def more():
        nonlocal n
        n += step
        return n
    return more


def steps(start, k):
    x = start
    while x < 100:
        yield x
        x = x * k


def work(out, i):
    kept = [2 ** (70 + i), i + 0.5, i]
    node = Node(kept[i % 3])
    for k in range(300):
        node.value = node.value + kept[k % 2 if i % 2 else 2]
        out[i] = [str(node.value)] * 3
    out[i] = node.value


def main():
    print(Node(1, Node(2.5, Node(None, Node(2**70)))).total(), Node(None).total(), Node(1, Node(2)).total())
    print([half(x) for x in (None, 1, 3, 0.5, 2.5, 2**80)])
    print(first_over([1, 2.5], 1), first_over([1, 2.5], 7), first_over([3], 0.5))
    print(with_none(1), with_none(0.5), with_none(None))
    print(spread(1), spread(1.5), spread(None))
    print(kind(1), kind(1.0), kind(None), kind(2**64))
    for step in (1, 0.5, 2**65):
        c = counter(step)
        c()
        print(c(), c())
    print(list(steps(1, 3)), list(steps(0.5, 4)))
    t = (0, 0.5)
    d = {"a": 1, "b": 1.5}
    print(t[0] + t[1], d["a"] + d["b"], {1: "i", 2.5: "f"}[t[1] * 5], 1 in [1.0, 2], [1, 2.0] == [1.0, 2])
    out = [None] * 6
    threads = [threading.Thread(target=work, args=(out, i)) for i in range(6)]
    for th in threads:
        th.start()
    for th in threads:
        th.join()
    print(out)


main()
