# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Lists in lists, in dicts and with None or tuples in them, given to typed code that changes or keeps them."""

import json

import dlib


def call(f, *args):
    """f a value of any type"""
    return f(*args)


def t(name, f):
    try:
        print(name, f())
    except TypeError as e:
        print(name, "TypeError", e)


def b():
    r = json.loads("[[1], [2]]")
    h = call(dlib.Rows, r)
    h.put()
    r[1].append(5)
    r.append(json.loads("[8]"))
    r[-1].append(6)
    return r, h.rows, r[0] is h.rows[0]


def c():
    r = [tuple(x) for x in json.loads('[[1, "a"]]')]
    h = call(dlib.Pairs, r)
    h.put()
    r.append((3, "q"))
    return r, h.ps


def e():
    xs = json.loads("[1]")
    call(dlib.opt, xs)
    xs.append("a")
    return xs


def f():
    xs = json.loads("[1]")
    call(dlib.some, xs)
    xs.append("a")
    return xs


def g():
    r = json.loads("[[1], [2]]")
    call(dlib.turned, r)
    r.append("x")
    return r


def h():
    d = {"a": json.loads("[1]")}
    dlib.got(d)
    dlib.each_value(d)
    d["a"].append(7)
    return d


for name, fn in (("h", h), ("b", b), ("c", c), ("e", e), ("f", f), ("g", g)):
    t(name, fn)
