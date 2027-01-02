# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Lists of dynamic code given to typed code: read, changed and given back, made for the call."""

import lib


def tried(f):
    try:
        return f()
    except Exception as e:
        return type(e).__name__


def called(f, xs):
    """f a value of any type"""
    print(f(xs), xs)


def go(xs):
    lib.sort_it(xs)
    print(xs, lib.total(xs))
    xs.append(9)
    print(lib.total(xs), xs)
    print(tried(lambda: lib.sort_bad(xs)), xs)
    print(lib.push(xs, 7), xs, lib.push(xs, lib.push(xs, 1)), xs)
    st = lib.Stack(list(xs))
    xs.append(8)
    print(st.items, xs)
    st = lib.Stack(xs[1:3])
    xs.pop()
    print(st.items, xs)
    fs = [2.5, 1.5]
    lib.fsort(fs)
    print(fs)
    rows = [[1, 2], xs]
    called(lib.rows_total, rows)
    rows[0].append(3)
    xs.append(1)
    called(lib.rows_total, rows)
    called(lib.total, xs)
    xs.append(1)
    seen = []
    lib.each(xs, lambda v: seen.append(v))
    xs.append(0)
    print(seen, xs)
    print(tried(lambda: lib.each(xs, lambda v: 1 // v)), xs)
    xs.append(4)
    print(lib.grow(xs), lib.put(xs), xs)
    print(lib.rebound(xs), lib.rebound_or_left(xs), lib.by_key(xs), xs)
    xs.append(5)
    print(lib.rebound_if(xs, True), xs, lib.rebound_if(xs, False), xs, lib.rebound_later(xs), xs)
    called(lib.rebound, xs)
    called(lib.by_key, xs)
    xs.append(6)
    print(xs)


for t in [[3, 1, 2], "s", 1]:
    if not isinstance(t, (int, str)):
        go(t)
called(len, "abc")
