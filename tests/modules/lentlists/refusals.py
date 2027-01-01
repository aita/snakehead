# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What a list that typed code holds or changes a copy of refuses, with a TypeError (docs/differences.md,
corpus_test.KNOWN_STDOUT)."""

import lib


def tried(name, f):
    try:
        f()
        print(name, "done")
    except TypeError as e:
        print(name, str(e))


def called(f, xs):
    """f a value of any type"""
    print(f(xs))


def kept(xs):
    st = lib.Stack(xs)
    tried("append", lambda: xs.append(1))
    try:
        xs[0] = 1
    except TypeError:
        print("store")
    try:
        xs[0:1] = []
    except TypeError:
        print("slice")
    try:
        del xs[0]
    except TypeError:
        print("del")
    try:
        xs += [1]
    except TypeError:
        print("+=")
    try:
        xs *= 2
    except TypeError:
        print("*=")
    for f in (lambda: xs.pop(), lambda: xs.sort(), lambda: xs.sort(key=str), lambda: xs.reverse(), lambda: xs.extend([1]), lambda: xs.insert(0, 1), lambda: xs.remove(1)):
        try:
            f()
            print("changed")
        except TypeError:
            print("not changed")
    print(lib.grow(xs), xs.copy() == st.items)
    print( len(xs), xs[0], xs[1:], sorted(xs), xs + [1], xs.index(2), xs.count(2), xs.copy(), [x for x in xs])
    try:
        xs.clear()
    except TypeError:
        print("clear")
    print(lib.put(xs))
    xs = xs + [3]
    xs.append(4)
    print(xs)


def go(xs):
    kept([1, 2] * 3)
    tried("read and changed", lambda: lib.each(xs, lambda v: xs.append(v)))
    xs.append(5)
    tried("twice", lambda: lib.two(xs, xs))
    tried("an int for a float", lambda: lib.fsort(xs))
    st = lib.Stack([])
    tried("by a name of any type", lambda: called(lib.sort_it, xs))
    tried("a kept row", lambda: called(lib.keep_row, [xs, [1]]))
    tried("changed after", lambda: xs.append(6))
    print(st.items)


for t in [[3, 1, 2], "s", 1]:
    if not isinstance(t, (int, str)):
        go(t)
called(len, "abc")
