# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What one operation on values of no known type costs: `ops.py NAME N` runs it N times.

Each function's loop does the same work beside the operation as `empty`'s, whose cost
measure.py --ops takes off. The values come out of a list, so that no compiler sees their types."""
import sys
from dataclasses import dataclass
from typing import Any


class Node:
    kind = 7

    def __init__(self, a, b):
        self.a = a
        self.b = b

    def get(self):
        return self.a

    def put(self, x, y):
        self.a = x
        return y


class Leaf(Node):
    def __init__(self, a, b):
        super().__init__(a, b)
        self.c = 0


class Money:
    """Its operators and special methods are the program's own."""

    def __init__(self, n):
        self.n = n

    def __add__(self, other):
        return self

    def __eq__(self, other):
        return True

    def __lt__(self, other):
        return False

    def __getitem__(self, i):
        return self.n

    def __setitem__(self, i, v):
        self.n = v

    def __len__(self):
        return 3

    def __bool__(self):
        return True

    def __contains__(self, x):
        return True

    def __call__(self, x):
        return x


@dataclass(frozen=True)
class Point:
    x: Any
    y: Any


def one(x):
    return x


def empty(n, v):
    r = v
    for i in range(n):
        r = v
    return r


def int_add(n, v):
    a = v[0]
    r = v
    for i in range(n):
        r = a + 1
    return r


def int_mod(n, v):
    a = v[0]
    r = v
    for i in range(n):
        r = a % 5
    return r


def int_and(n, v):
    a = v[0]
    r = v
    for i in range(n):
        r = a & 5
    return r


def int_less(n, v):
    a = v[0]
    r = v
    for i in range(n):
        if a < 3:
            r = a
    return r


def int_equal(n, v):
    a = v[0]
    r = v
    for i in range(n):
        if a == 3:
            r = a
    return r


def float_mul(n, v):
    a = v[1]
    r = v
    for i in range(n):
        r = a * 1.5
    return r


def truth(n, v):
    a = v[0]
    r = v
    for i in range(n):
        if a:
            r = v
    return r


def is_none(n, v):
    a = v[0]
    r = v
    for i in range(n):
        if a is None:
            r = a
    return r


def attr_read(n, v):
    o = v[2]
    r = v
    for i in range(n):
        r = o.b
    return r


def attr_write(n, v):
    o = v[2]
    for i in range(n):
        o.b = i
    return o.b


def class_attr(n, v):
    o = v[2]
    r = v
    for i in range(n):
        r = o.kind
    return r


def method(n, v):
    o = v[2]
    r = v
    for i in range(n):
        r = o.get()
    return r


def method_args(n, v):
    o = v[2]
    r = v
    for i in range(n):
        r = o.put(i, i)
    return r


def func(n, v):
    r = v
    for i in range(n):
        r = one(v)
    return r


def func_value(n, v):
    f = v[6]
    r = v
    for i in range(n):
        r = f(v)
    return r


def new_object(n, v):
    r = v
    for i in range(n):
        r = Node(i, i)
    return r.a


def list_index(n, v):
    a = v[3]
    r = v
    for i in range(n):
        r = a[1]
    return r


def list_store(n, v):
    a = v[3]
    for i in range(n):
        a[1] = i
    return a


def list_append(n, v):
    a = []
    for i in range(n):
        a.append(i)
    return a[0]


def list_walk(n, v):
    a = [0] * n
    r = v
    for x in a:
        r = x
    return r


def list_new(n, v):
    r = v
    for i in range(n):
        r = [i, i]
    return r


def tuple_unpack(n, v):
    t = v[7]
    r = v
    for i in range(n):
        x, y = t
        r = x
    return r


def dict_get(n, v):
    d = v[4]
    r = v
    for i in range(n):
        r = d["b"]
    return r


def dict_store(n, v):
    d = v[4]
    for i in range(n):
        d["b"] = i
    return d["b"]


def str_equal(n, v):
    s = v[5]
    r = v
    for i in range(n):
        if s == "abd":
            r = s
    return r


def str_add(n, v):
    s = v[5]
    r = v
    for i in range(n):
        r = s + "x"
    return r


def length(n, v):
    a = v[3]
    r = v
    for i in range(n):
        r = len(a)
    return r


def smaller(n, v):
    a = v[0]
    r = v
    for i in range(n):
        r = min(a, i)
    return r


def is_instance(n, v):
    o = v[2]
    r = v
    for i in range(n):
        if isinstance(o, Leaf):
            r = o
    return r.b


def to_int(n, v):
    a = v[1]
    r = v
    for i in range(n):
        r = int(a)
    return r


def frozen_read(n, v):
    o = v[9]
    r = v
    for i in range(n):
        r = o.y
    return r


def class_value(n, v):
    o = v[10]
    r = v
    for i in range(n):
        r = o(i, i)
    return r


def obj_add(n, v):
    o = v[8]
    r = v
    for i in range(n):
        r = o + i
    return r


def obj_iadd(n, v):
    o = v[8]
    r = v
    for i in range(n):
        o += i
    return r


def obj_equal(n, v):
    o = v[8]
    r = v
    for i in range(n):
        if o == i:
            r = o
    return r


def obj_less(n, v):
    o = v[8]
    r = v
    for i in range(n):
        if o < o:
            r = o
    return r


def obj_item(n, v):
    o = v[8]
    r = v
    for i in range(n):
        r = o[1]
    return r


def obj_store(n, v):
    o = v[8]
    r = v
    for i in range(n):
        o[1] = i
    return r


def obj_len(n, v):
    o = v[8]
    r = v
    for i in range(n):
        r = len(o)
    return r


def obj_truth(n, v):
    o = v[8]
    r = v
    for i in range(n):
        if o:
            r = o
    return r


def obj_in(n, v):
    o = v[8]
    r = v
    for i in range(n):
        if i in o:
            r = o
    return r


def obj_call(n, v):
    o = v[8]
    r = v
    for i in range(n):
        r = o(i)
    return r


def bytes_index(n, v):
    o = v[11]
    r = v
    for i in range(n):
        r = o[1]
    return r


def bytearray_index(n, v):
    o = v[12]
    r = v
    for i in range(n):
        r = o[1]
    return r


def bytearray_store(n, v):
    o = v[12]
    r = v
    for i in range(n):
        o[1] = 65
    return r


def tuple_index(n, v):
    o = v[7]
    r = v
    for i in range(n):
        r = o[1]
    return r


def str_index(n, v):
    o = v[5]
    r = v
    for i in range(n):
        r = o[1]
    return r


def list_last(n, v):
    o = v[3]
    r = v
    for i in range(n):
        r = o[-1]
    return r


def bytes_len(n, v):
    o = v[11]
    r = v
    for i in range(n):
        r = len(o)
    return r


def str_len(n, v):
    o = v[5]
    r = v
    for i in range(n):
        r = len(o)
    return r


def dict_len(n, v):
    o = v[4]
    r = v
    for i in range(n):
        r = len(o)
    return r


def str_truth(n, v):
    o = v[5]
    r = v
    for i in range(n):
        if o:
            r = o
    return r


def dict_truth(n, v):
    o = v[4]
    r = v
    for i in range(n):
        if o:
            r = o
    return r


def float_truth(n, v):
    o = v[1]
    r = v
    for i in range(n):
        if o:
            r = o
    return r


def int_mul(n, v):
    o = v[0]
    r = v
    for i in range(n):
        r = o * 3
    return r


def int_shift(n, v):
    o = v[0]
    r = v
    for i in range(n):
        r = o >> 1
    return r


def int_div(n, v):
    o = v[0]
    r = v
    for i in range(n):
        r = o // 2
    return r


def float_div(n, v):
    o = v[1]
    r = v
    for i in range(n):
        r = o / 1.5
    return r


def mixed_add(n, v):
    o = v[0]
    r = v
    for i in range(n):
        r = o + 0.5
    return r


def mixed_less(n, v):
    o = v[0]
    r = v
    for i in range(n):
        if o < 0.5:
            r = o
    return r


def int_abs(n, v):
    o = v[0]
    r = v
    for i in range(n):
        r = abs(o)
    return r


def float_abs(n, v):
    o = v[1]
    r = v
    for i in range(n):
        r = abs(o)
    return r


def float_smaller(n, v):
    o = v[1]
    r = v
    for i in range(n):
        r = min(o, 1.5)
    return r


def range_of(n, v):
    o = v[0]
    r = v
    for i in range(n):
        for j in range(o, o + 1):
            r = o
    return r


def list_short(n, v):
    o = v[13]
    r = v
    for i in range(n):
        for x in o:
            r = x
    return r


def int_in(n, v):
    o = v[3]
    r = v
    for i in range(n):
        if 2 in o:
            r = o
    return r


def str_in(n, v):
    o = v[4]
    r = v
    for i in range(n):
        if "b" in o:
            r = o
    return r


def main():
    name = sys.argv[1] if len(sys.argv) > 1 else "int_add"
    n = int(sys.argv[2]) if len(sys.argv) > 2 else 10
    v = [7, 2.5, Leaf(1, 2), [1, 2, 3], {"a": 1, "b": 2}, "abc", one, (1, 2), Money(1), Point(1, 2), Node, b"abc", bytearray(b"abc"), [5]]
    tests = {
        "empty": empty, "int_add": int_add, "int_mod": int_mod, "int_and": int_and, "int_less": int_less, "int_equal": int_equal,
        "float_mul": float_mul, "truth": truth, "is_none": is_none, "attr_read": attr_read, "attr_write": attr_write,
        "class_attr": class_attr, "method": method, "method_args": method_args, "func": func, "func_value": func_value,
        "new_object": new_object, "list_index": list_index, "list_store": list_store, "list_append": list_append,
        "list_walk": list_walk, "list_new": list_new, "tuple_unpack": tuple_unpack, "dict_get": dict_get, "dict_store": dict_store,
        "str_equal": str_equal, "str_add": str_add, "length": length, "smaller": smaller, "is_instance": is_instance, "to_int": to_int,
        "frozen_read": frozen_read, "class_value": class_value, "obj_add": obj_add, "obj_iadd": obj_iadd, "obj_equal": obj_equal,
        "obj_less": obj_less, "obj_item": obj_item, "obj_store": obj_store, "obj_len": obj_len, "obj_truth": obj_truth,
        "obj_in": obj_in, "obj_call": obj_call,
        "bytes_index": bytes_index, "bytearray_index": bytearray_index, "bytearray_store": bytearray_store,
        "tuple_index": tuple_index, "str_index": str_index, "list_last": list_last, "bytes_len": bytes_len, "str_len": str_len,
        "dict_len": dict_len, "str_truth": str_truth, "dict_truth": dict_truth, "float_truth": float_truth, "int_mul": int_mul,
        "int_shift": int_shift, "int_div": int_div, "float_div": float_div, "mixed_add": mixed_add, "mixed_less": mixed_less,
        "int_abs": int_abs, "float_abs": float_abs, "float_smaller": float_smaller, "range_of": range_of,
        "list_short": list_short, "int_in": int_in, "str_in": str_in,
    }
    if name == "list":
        print(" ".join(tests))
        return
    r = tests[name](n, v)
    print(r is not None)


main()
