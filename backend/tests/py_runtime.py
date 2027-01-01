# SPDX-License-Identifier: MIT
"""The runtime that `snkpy` code calls, for MIR's interpreter: large ints, lists, dicts and strs in Python.

A list is laid out as the VM's, since the ops read it; the rest are objects whose contents are kept here.
"""

from __future__ import annotations

import operator
import struct
from collections.abc import Callable
from pathlib import Path
from typing import Any

from snkbe.interp import Host
from snkpy.image import Image, read_image
from snkpy.natives import read_signatures
from snkbe.machine import Machine, Ptr, Scalar
from snkbe.ty import DATA, F64, I8, I64, PTR, Type

SMALL = 1 << 62
HEAD = 100  # the first word of a list, and its kind on top (front.py, LIST_OF_ANYS)
OFFSET = 1 << 49  # of a float in an Any
SIZES = {0: 8, 1: 8, 2: 8, 3: 1, 4: 8}  # by the kind of a list (image_format.hpp)
KINDS = {0: I64, 1: I64, 2: F64, 3: I8, 4: PTR}


DYNAMIC: dict[int, Callable[[Any, Any], Any]] = {
    0: operator.add, 1: operator.sub, 2: operator.mul, 4: operator.truediv, 5: operator.floordiv, 6: operator.mod,
    13: operator.eq, 14: operator.ne, 15: operator.lt, 16: operator.le, 17: operator.gt, 18: operator.ge, 38: operator.getitem,
}  # fmt: skip


STRS: dict[str, Callable[..., Any]] = {
    "snk_str_add": operator.add, "snk_str_item": operator.getitem, "snk_str_slice": lambda s, i, j: s[i:j], "snk_str_in": lambda x, s: x in s,
    "snk_str_eq": operator.eq, "snk_str_ne": operator.ne, "snk_str_gt": operator.gt, "snk_str_zfill": str.zfill, "snk_str_find": str.find,
    "snk_int_abs": abs, "snk_min2_i": min,
}  # fmt: skip
PURE = ["snk_str_find", "snk_min2_i"]  # they cannot raise: their signature says so
BACK = {"snk_str_item": "s", "snk_str_slice": "s"}


def signed(w: int) -> int:
    w &= (1 << 64) - 1
    return w - (1 << 64) if w >> 63 else w


def load_image(data: bytes) -> Image:
    image = read_image(data)
    image.signatures = read_signatures((Path(__file__).resolve().parent.parent / "snkpy" / "natives.sig").read_text())
    return image


class Runtime:
    def __init__(self, constants: list[int | float | str | bytes], fields: list[int], classrefs: list[str] | None = None) -> None:
        self.constants = constants
        self.fields = fields  # of each class, how many
        self.classrefs = classrefs or []
        self.large: list[int] = []
        self.objects: dict[int, object] = {}
        self.calls: dict[str, int] = {}
        self.raised = ""
        self.seen: dict[int, dict[int, list[str]]] = {}  # by function, pc and operand: the kinds of Anys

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
        m.store(I64, 1, p, 0)
        return p

    def key(self, v: Scalar) -> object:
        return self.objects[v.addr] if isinstance(v, Ptr) else self.number(v)

    def back(self, m: Machine, k: object) -> Scalar:
        return self.object(m, k) if isinstance(k, str) else self.word(int(str(k)))

    # Anys

    def box(self, m: Machine, x: object) -> int:
        """A value as an Any's word."""
        if x is None or isinstance(x, bool):
            return 0 if x is None else 6 + x
        if isinstance(x, int) and -(1 << 47) <= x < 1 << 47:
            return signed(0xFFFF << 48 | x & (1 << 48) - 1)
        if isinstance(x, float):
            return signed((0x7FF8 << 48 if x != x else struct.unpack("<Q", struct.pack("<d", x))[0]) + OFFSET)
        if isinstance(x, list):
            p = self.new_list(m, 0, 0)
            for item in x:
                self.append(m, p, I64, self.box(m, item))
            return p.addr
        return self.object(m, x).addr

    def unbox(self, m: Machine, v: Scalar) -> object:
        assert isinstance(v, int)
        w = v & (1 << 64) - 1
        if w >> 48 == 0xFFFF:
            n = w & (1 << 48) - 1
            return n - (1 << 48) if n >> 47 else n
        if w >= OFFSET:
            return struct.unpack("<d", struct.pack("<Q", w - OFFSET))[0]
        if w <= 7:
            return None if w == 0 else w == 7
        if w in self.objects:
            return self.objects[w]
        p = m.find(DATA, w)
        data = self.at(m, PTR, p, 8)
        assert isinstance(data, Ptr)
        return [self.unbox(m, self.at(m, I64, data, 8 * i)) for i in range(self.size(m, p, 16))]

    def snk_record(self, m: Machine, key: int, v: Scalar) -> list[Scalar]:
        x = self.unbox(m, v) if not isinstance(v, int) or not 7 < v < 1 << 48 or v in self.objects else []
        kind = type(x).__name__
        have = self.seen.setdefault(key >> 32, {}).setdefault(key & 0xFFFFFFFF, [])
        if kind not in have:
            have.append(kind)
        return []

    def snk_box_int(self, m: Machine, v: Scalar) -> list[Scalar]:
        return [self.box(m, self.number(v))]

    def attempt(self, m: Machine, does: Callable[[], object], other: Scalar) -> list[Scalar]:
        """What an operation gives as an Any, and whether it raised."""
        try:
            return [self.box(m, does()), 0]
        except (TypeError, ZeroDivisionError, IndexError, OverflowError) as e:
            self.raised = type(e).__name__
            return [other, 1]

    def snk_dyn(self, m: Machine, which: int, a: Scalar, b: Scalar) -> list[Scalar]:
        x, y = self.unbox(m, a), self.unbox(m, b)
        return self.attempt(m, lambda: DYNAMIC[which](x, y), 0)

    def snk_dyn_test(self, m: Machine, which: int, a: Scalar, b: Scalar) -> list[Scalar]:
        x, y = self.unbox(m, a), self.unbox(m, b)
        word, raised = self.attempt(m, lambda: DYNAMIC[which](x, y), 6)
        return [int(word == 7), raised]

    def snk_dyn_len(self, m: Machine, a: Scalar) -> list[Scalar]:
        x: Any = self.unbox(m, a)
        try:
            return [self.word(len(x)), 0]
        except TypeError:
            self.raised = "TypeError"
            return [0, 1]

    def snk_dyn_builtin(self, m: Machine, name: int) -> list[Scalar]:
        return [0]  # (the mark of a variable that is not set: nothing here reads one)

    def snk_to_float(self, m: Machine, a: Scalar) -> list[Scalar]:
        x = self.unbox(m, a)
        if isinstance(x, float):
            return [x, 0]
        self.raised = "TypeError"
        return [0.0, 1]

    def snk_to_int(self, m: Machine, a: Scalar) -> list[Scalar]:
        x = self.unbox(m, a)
        if isinstance(x, int):
            return [self.word(x), 0]
        self.raised = "TypeError"
        return [0, 1]

    def snk_compare(self, m: Machine, which: int, a: Scalar, b: float) -> list[Scalar]:
        return [int(DYNAMIC[13 + which](self.number(a), b))]

    def snk_raise_zero(self, m: Machine) -> list[Scalar]:
        self.raised = "ZeroDivisionError"
        return []

    # what works on strs and numbers alone, by the name that front.py gives it

    def plain(self, name: str) -> Host:
        def text(p: Scalar) -> str:
            assert isinstance(p, Ptr)
            return str(self.objects[p.addr])

        def call(m: Machine, a: list[Scalar]) -> list[Scalar]:
            args: list[Any] = [text(x) if isinstance(x, Ptr) and x.addr in self.objects else x for x in a]
            self.calls[name] = self.calls.get(name, 0) + 1
            try:
                x = STRS[name](*[self.number(v) if isinstance(v, int) else v for v in args])
            except (IndexError, ValueError, OverflowError) as e:
                self.raised = type(e).__name__
                x = None
                kind = BACK[name]
                return [m.find(DATA, 0) if kind == "s" else 0.0 if kind == "f" else 0, 1]
            out: Scalar = self.object(m, x) if isinstance(x, str) else int(x) if isinstance(x, bool) else self.word(x) if isinstance(x, int) else x
            return [out] if name in PURE else [out, 0]

        return call

    def snk_new_exception(self, m: Machine, of: int, *_said: Scalar) -> list[Scalar]:
        return [self.object(m, self.classrefs[of])]

    def snk_raise(self, m: Machine, p: Ptr) -> list[Scalar]:
        self.raised = str(self.objects[p.addr])
        return []

    def snk_str_of(self, m: Machine, a: Scalar, t: int) -> list[Scalar]:
        return [self.object(m, str(self.number(a))), 0]  # (of an int alone)

    def snk_float_to_int(self, m: Machine, x: float) -> list[Scalar]:
        return [self.word(int(x)), 0]

    def items(self, m: Machine, p: Ptr) -> list[Scalar]:
        data = self.at(m, PTR, p, 8)
        assert isinstance(data, Ptr)
        return [self.at(m, I64, data, 8 * i) for i in range(self.size(m, p, 16))]

    def snk_list_reverse(self, m: Machine, p: Ptr) -> list[Scalar]:
        for i, v in enumerate(reversed(self.items(m, p))):
            self.set_word(m, p, i, I64, v)
        return [0]

    def snk_sorted_i(self, m: Machine, p: Ptr, *_more: Scalar) -> list[Scalar]:
        out = self.new_list(m, 1, 0)
        for n in sorted(self.number(v) for v in self.items(m, p)):
            self.append(m, out, I64, self.word(n))
        return [out]

    def snk_max_i(self, m: Machine, p: Ptr, *_more: Scalar) -> list[Scalar]:
        some = self.items(m, p)
        if some:
            return [self.word(max(self.number(v) for v in some)), 0]
        self.raised = "ValueError"
        return [0, 1]

    def snk_list_in(self, m: Machine, v: Scalar, p: Ptr, t: int) -> list[Scalar]:
        return [int(self.number(v) in [self.number(x) for x in self.items(m, p)]), 0]

    # lists: the type, the data, the size, the capacity

    def new_list(self, m: Machine, kind: int, size: int) -> Ptr:
        p = m.allocate("a list", DATA, 32, 8, True)
        room = max(size, 4)
        self.put(m, I64, kind + HEAD, p, 0)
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
        kind, n = self.size(m, p, 0) - HEAD, self.size(m, p, 16)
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
                # (front.py has a name for each number and type of arguments)
                for more in ["", "_2", "_3"]:
                    out[name + more] = self.counted(name)
        for name in STRS:
            out[name] = self.plain(name)
        for op in ["add", "sub", "mul", "and", "or", "xor", "mod", "floordiv", "eq", "lt"]:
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
            if op in ["mod", "floordiv"]:
                if y == 0:
                    self.raised = "ZeroDivisionError"
                    return [0, 1]
                return [self.word(x % y if op == "mod" else x // y), 0]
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

    def snk_list_fill(self, m: Machine, p: Ptr, v: Scalar, n: Scalar) -> list[Scalar]:
        """[v] * n, into a list that has v's kind and is empty."""
        for _ in range(self.number(n)):
            self.append(m, p, KINDS[self.size(m, p, 0) - HEAD], v)
        return [0]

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
