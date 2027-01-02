# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A set whose elements are found to be of one type: dynamic code holds the set itself, and each method that changes
# it gives CPython's elements in CPython's order (pop() goes on from where the pop() before it ended).
def pops():
    s = {5, 3, 17, 9, 33, 1, 100, -1, -7}
    print(s)
    print(s.pop(), s.pop(), s)
    s.add(1000)
    s.add(33)
    print(s.pop(), s)
    while s:
        print(s.pop(), len(s))
    try:
        s.pop()
    except KeyError as e:
        print("KE", e)
    s.add(4)
    print(s, s.pop(), s)


def updates():
    s = {5, 3, 17, 9, 33, 1, 100, -1, -7}
    print(s)
    s.intersection_update([5, 9, 33, 1, 100, 1000], (9, 5, 100, 1))
    print(s)
    s.difference_update([9, 12, 12], (1,), range(3))
    print(s)
    s.symmetric_difference_update([33, 34, 34, 5])
    print(s)
    s.update({7: "a", 41: "b"}, {8, 16})
    print(s)
    s.update(range(200, 400, 7))
    s.difference_update(range(0, 390))
    print(s, s.pop(), s)
    s.symmetric_difference_update({8: 1})
    s.intersection_update({8: 1, 9: 2})
    print(s)
    s.intersection_update()
    s.difference_update()
    print(s)


def raises():
    s = {1, 2, 3}
    print(s)

    def some():
        yield 1
        raise ValueError("stops")

    for change in (s.intersection_update, s.symmetric_difference_update, s.difference_update):
        try:
            change(some())
        except ValueError as e:
            print(e, s)
    for change in (s.intersection_update, s.difference_update, s.symmetric_difference_update):
        try:
            change([[1]])
        except TypeError as e:
            print("TE", s)


def texts():
    t = {"a", "b", "c", "d"}
    print(len(t))
    taken = [t.pop(), t.pop()]
    print(len(t), sorted(taken + list(t)))
    t.difference_update(["zz"], taken)
    t.intersection_update("abcd")
    t.symmetric_difference_update("ab")
    print(len(t), all(x in "abcd" for x in t))


pops()
updates()
raises()
texts()
