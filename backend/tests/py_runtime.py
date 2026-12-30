# SPDX-License-Identifier: MIT
"""The runtime that `snkpy` code calls, for MIR's interpreter: large ints, lists, dicts and strs in Python.

A list is laid out as the VM's, since the ops read it; the rest are objects whose contents are kept here.
"""

from __future__ import annotations

from snkbe.interp import Host
from snkbe.machine import Machine, Ptr, Scalar
from snkbe.ty import DATA, F64, I8, I64, PTR, Type

SMALL = 1 << 62
SIZES = {1: 8, 2: 8, 3: 1, 4: 8}  # by the kind of a list (image_format.hpp)


class Runtime:
    def __init__(self, constants: list[int | float | str | bytes], fields: list[int]) -> None:
        self.constants = constants
        self.fields = fields  # of each class, how many
        self.large: list[int] = []
        self.objects: dict[int, object] = {}
        self.calls: dict[str, int] = {}
        self.raised = ""

    # an int's word

    def word(self, n: int) -> int:
        if -SMALL <= n < SMALL:
            return 2 * n
        self.large.append(n)
        return 2 * len(self.large) - 1

    def number(self, w: Scalar) -> int:
        assert isinstance(w, int)
        return self.large[w >> 1] if w & 1 else w >> 1

    def object(self, m: Machine, what: object) -> Ptr:
        p = m.allocate("an object", DATA, 16, 8, True)
        self.objects[p.addr] = what
        return p

    def key(self, v: Scalar) -> object:
        return self.objects[v.addr] if isinstance(v, Ptr) else self.number(v)

    def back(self, m: Machine, k: object) -> Scalar:
        return self.object(m, k) if isinstance(k, str) else self.word(int(str(k)))

    # lists: the type, the data, the size, the capacity

    def new_list(self, m: Machine, kind: int, size: int) -> Ptr:
        p = m.allocate("a list", DATA, 32, 8, True)
        room = max(size, 4)
        self.put(m, I64, kind, p, 0)
        self.put(m, PTR, m.allocate("a list's items", DATA, room * SIZES[kind], 8, True), p, 8)
        self.put(m, I64, size, p, 16)
        self.put(m, I64, room, p, 24)
        return p

    def put(self, m: Machine, t: Type, v: Scalar, p: Ptr, at: int) -> None:
        m.store(t, v, m.move(p, DATA, at), 0)

    def at(self, m: Machine, t: Type, p: Ptr, at: int) -> Scalar:
        return m.load(t, m.move(p, DATA, at), 0)

    def size(self, m: Machine, p: Ptr, at: int) -> int:
        n = self.at(m, I64, p, at)
        assert isinstance(n, int)
        return n

    def append(self, m: Machine, p: Ptr, t: Type, v: Scalar) -> None:
        n, width = self.size(m, p, 16), 1 if t == I8 else 8
        data = self.at(m, PTR, p, 8)
        assert isinstance(data, Ptr)
        if n == self.size(m, p, 24):
            more = m.allocate("a list's items", DATA, 2 * n * width, 8, True)
            m.copy(more, data, n * width, False)
            m.release(data)
            data = more
            self.put(m, PTR, data, p, 8)
            self.put(m, I64, 2 * n, p, 24)
        self.put(m, t, v, data, n * width)
        self.put(m, I64, n + 1, p, 16)

    def repeat(self, m: Machine, p: Ptr, times: int) -> Ptr:
        kind, n = self.size(m, p, 0), self.size(m, p, 16)
        out = self.new_list(m, kind, n * max(times, 0))
        old, new = self.at(m, PTR, p, 8), self.at(m, PTR, out, 8)
        assert isinstance(old, Ptr) and isinstance(new, Ptr)
        for i in range(max(times, 0)):
            m.copy(m.move(new, DATA, i * n * SIZES[kind]), old, n * SIZES[kind], False)
        return out

    def hosts(self) -> dict[str, Host]:
        out: dict[str, Host] = {}
        for name in dir(self):
            if name.startswith("snk_"):
                out[name] = self.counted(name)
        for op in ["add", "sub", "mul", "and", "or", "xor", "mod", "eq", "lt"]:
            out[f"snk_int_{op}"] = self.arithmetic(op)
        return out

    def counted(self, name: str) -> Host:
        does = getattr(self, name)

        def call(m: Machine, a: list[Scalar]) -> list[Scalar]:
            self.calls[name] = self.calls.get(name, 0) + 1
            got: list[Scalar] = does(m, *a)
            return got

        return call

    def arithmetic(self, op: str) -> Host:
        def call(m: Machine, a: list[Scalar]) -> list[Scalar]:
            name = f"snk_int_{op}"
            self.calls[name] = self.calls.get(name, 0) + 1
            x, y = self.number(a[0]), self.number(a[1])
            if op == "mod":
                if y == 0:
                    self.raised = "ZeroDivisionError"
                    return [0, 1]
                return [self.word(x % y), 0]
            if op in ["eq", "lt"]:
                return [int(x == y if op == "eq" else x < y)]
            gives = {"add": x + y, "sub": x - y, "and": x & y, "or": x | y, "xor": x ^ y, "mul": x * y}
            return [self.word(gives[op])]

        return call

    # the functions

    def snk_int_to_f64(self, m: Machine, a: Scalar) -> list[Scalar]:
        try:
            return [float(self.number(a)), 0]
        except OverflowError:
            self.raised = "OverflowError"
            return [0.0, 1]

    def snk_raise_index(self, m: Machine) -> list[Scalar]:
        self.raised = "IndexError"
        return []

    def snk_constant(self, m: Machine, k: int) -> list[Scalar]:
        return [self.object(m, self.constants[k])]

    def snk_new(self, m: Machine, k: int) -> list[Scalar]:
        size = 16 + 8 * self.fields[k]
        p = m.allocate("an object", DATA, size, 8, True)
        m.fill(p, 0, size)
        return [p]

    def snk_store_int(self, m: Machine, p: Ptr, v: Scalar) -> list[Scalar]:
        m.store(I64, v, p, 0)
        return []

    def snk_store_ref(self, m: Machine, p: Ptr, v: Scalar) -> list[Scalar]:
        m.store(PTR, v, p, 0)
        return []

    def snk_list_new(self, m: Machine, kind: int) -> list[Scalar]:
        return [self.new_list(m, kind, 0)]

    def snk_list_append_int(self, m: Machine, p: Ptr, v: Scalar) -> list[Scalar]:
        self.append(m, p, I64, v)
        return []

    def snk_list_append_float(self, m: Machine, p: Ptr, v: Scalar) -> list[Scalar]:
        self.append(m, p, F64, v)
        return []

    def snk_list_append_bool(self, m: Machine, p: Ptr, v: Scalar) -> list[Scalar]:
        self.append(m, p, I8, v)
        return []

    def snk_list_append_ref(self, m: Machine, p: Ptr, v: Scalar) -> list[Scalar]:
        self.append(m, p, PTR, v)
        return []

    def set_word(self, m: Machine, p: Ptr, k: int, t: Type, v: Scalar) -> list[Scalar]:
        data = self.at(m, PTR, p, 8)
        assert isinstance(data, Ptr)
        self.put(m, t, v, data, 8 * k)
        return []

    def snk_list_set_int(self, m: Machine, p: Ptr, k: int, v: Scalar) -> list[Scalar]:
        return self.set_word(m, p, k, I64, v)

    def snk_list_set_ref(self, m: Machine, p: Ptr, k: int, v: Scalar) -> list[Scalar]:
        return self.set_word(m, p, k, PTR, v)

    def snk_list_repeat(self, m: Machine, p: Ptr, n: Scalar) -> list[Scalar]:
        return [self.repeat(m, p, self.number(n)), 0]

    def snk_str_len(self, m: Machine, p: Ptr) -> list[Scalar]:
        return [self.word(len(str(self.objects[p.addr])))]

    def dict(self, p: Ptr) -> dict[object, Scalar]:
        d = self.objects[p.addr]
        assert isinstance(d, dict)
        return d

    def snk_dict_new(self, m: Machine, kind: int) -> list[Scalar]:
        return [self.object(m, {})]

    def snk_dict_len(self, m: Machine, p: Ptr) -> list[Scalar]:
        return [self.word(len(self.dict(p)))]

    def snk_dict_set(self, m: Machine, p: Ptr, k: Scalar, v: Scalar) -> list[Scalar]:
        self.dict(p)[self.key(k)] = v
        return []

    def snk_dict_item(self, m: Machine, p: Ptr, k: Scalar) -> list[Scalar]:
        d = self.dict(p)
        if self.key(k) in d:
            return [d[self.key(k)], 0]
        self.raised = "KeyError"
        return [0, 1]

    def snk_dict_get(self, m: Machine, p: Ptr, k: Scalar, other: Scalar) -> list[Scalar]:
        return [self.dict(p).get(self.key(k), other)]

    def snk_dict_next_pos(self, m: Machine, p: Ptr, at: Scalar, step: Scalar, size: Scalar) -> list[Scalar]:
        i = self.number(at)
        return [self.word(i if i < len(self.dict(p)) else -1), 0]

    def snk_dict_item_at(self, m: Machine, p: Ptr, at: Scalar, what: Scalar, more: Scalar) -> list[Scalar]:
        return [self.back(m, list(self.dict(p))[self.number(at)]), 0]
