# SPDX-License-Identifier: MIT
"""The bodies of short functions in place of a loop's calls, in the bytecode itself (docs/design/mir-calls.md).

The caller's words stay where they are. A call becomes `INTO`, which goes to a **region** behind them: the callee's words at the same distances,
its register r being A + r, as it is in the VM, whose windows overlap. A `RET` goes to a stub behind the region: the value to A, and on behind
the call. A block that ends in a `raise` is a `HALT`: the loop is left there.
"""

from __future__ import annotations

from snkpy import image as im
from snkpy.front import R_A, R_AB, R_ABC, R_AC, R_B, R_BC, R_CHECK, R_FROM_A, R_FROM_B, R_NEWEXC, R_NONE, R_SLICE, READS, WRITES
from snkpy.image import Func, Image, Region
from snkpy.kinds import *
from snkpy.opcodes import *

LONGEST = 80  # instructions, with what it calls
LONGEST_CASE = 160  # ... of a method for the objects of one class, where a call tells a few classes apart, and
MOST_WORDS = 1000  # ... and where so many words went in already, none goes in so
CALLS = 20  # ... a call that stays one counts as so many
CASES = 480  # ... of all that go in so
ITSELF = 60  # ... of a function whose own body goes in where it calls itself, once: the calls within that body stay
MOST_CLASSES = 4  # that a call of a method tells apart by their types
DEEPEST = 6  # calls that are open at once
A_READ = [R_A, R_AB, R_ABC, R_AC, R_FROM_A, R_CHECK]
B_READ = [R_B, R_BC, R_AB, R_ABC, R_FROM_B, R_SLICE]
C_READ = [R_BC, R_ABC, R_AC, R_SLICE]


def moved(w: int, shift: int) -> int:
    """An instruction whose registers are `shift` further."""
    op, c = w & 255, w >> 24
    how = READS[op]
    if WRITES[op] or how in A_READ:
        w += shift << 8
    if op == FUNC and c == 0:  # (b says whether it is a module's function, of which there is one value)
        return w
    if how in B_READ or how in [R_NEWEXC, R_CHECK] and c:
        w += shift << 16
    if how in C_READ:
        w += shift << 24
    return w


class Inliner:
    def __init__(self, kinds: Kinds, allowed: list[bool], most: int) -> None:
        self.k = kinds
        self.image: Image = kinds.image
        self.allowed = allowed
        self.most = most  # registers
        self.lengths: dict[str, int] = {}  # of functions that can go in, if they are short; -1: it cannot
        self.under_way: dict[str, bool] = {}
        self.below: dict[str, list[str]] = {}  # the classes that derive from one directly

    def methods(self, t: list[int], slot: int) -> list[tuple[str, str]]:
        """The classes that an object of type t can be of, each with the function that a call by this slot leads to."""
        if t[0] == im.OPT:
            t = self.image.types[t[1]]
        out: list[tuple[str, str]] = []
        if t[0] != im.CLASS or t[1] >= len(self.image.classrefs) or self.image.classrefs[t[1]] not in self.image.classes:
            return out
        if not self.below:
            for name in self.image.classes:
                base = self.image.classes[name].base
                if base not in self.below:
                    self.below[base] = []
                self.below[base].append(name)
        todo = [self.image.classrefs[t[1]]]
        while todo:
            name = todo.pop()
            table = self.image.classes[name].vtable
            if slot < len(table) and table[slot]:
                out.append((name, table[slot]))
            todo += self.below.get(name, [])
        return out

    def method(self, t: list[int], slot: int) -> str:
        """The one function that a call by this slot of an object of type t can lead to; "" if there are several."""
        found = [f for _, f in self.methods(t, slot)]
        return found[0] if found and all([f == found[0] for f in found]) else ""

    def raises(self, name: str) -> bool:
        """Whether a function does nothing but raise: a method that the classes below have to have."""
        if name not in self.image.functions:
            return False
        code = Code(self.image.functions[name])
        code.decode()
        return code.f.code[code.block(0)[-1]] & 255 == RAISE

    def told_apart(self, t: list[int], slot: int) -> list[tuple[int, str]]:
        """The few classes, by their numbers, that a method's call tells apart itself, each with its function; [] if they are many."""
        some = [(c, f) for c, f in self.methods(t, slot) if not self.raises(f)]
        if not 2 <= len(some) <= MOST_CLASSES or any([c not in self.image.classrefs or f not in self.image.functions for c, f in some]):
            return []
        return [(self.image.classrefs.index(c), f) for c, f in some]

    def callee(self, func: Func, pc: int, known: list[list[int]]) -> str:
        """The function that a call leads to, if that is known; `known`: the registers' types before each instruction."""
        w = func.code[pc]
        if w & 255 == CALL:
            return self.image.funcrefs[func.code[pc + 1]]
        if not known or not known[pc]:
            return ""
        t = known[pc][w >> 8 & 255]
        return self.method(self.k.all[t], func.code[pc + 1]) if t >= 0 else ""

    def quiet(self, native: str) -> bool:
        return native in self.image.signatures and self.image.signatures[native].effects is not None

    def ends_in_raise(self, code: Code, start: int) -> bool:
        return code.f.code[code.block(start)[-1]] & 255 in [RAISE, RERAISE]

    def length(self, name: str, known: dict[str, list[list[int]]]) -> int:
        """How many instructions go in with this function; -1: it cannot. `known`: by function, for its methods' calls. What it calls and is too
        long stays a call."""
        if name in self.lengths:
            return self.lengths[name]
        self.lengths[name] = -1
        self.under_way[name] = True
        n = self.counted(name, known)
        self.under_way.pop(name)
        self.lengths[name] = n
        return n

    def counted(self, name: str, known: dict[str, list[list[int]]]) -> int:
        if name not in self.image.functions:
            return -1
        f = self.image.functions[name]
        if f.code[0] & 255 == GEN or f.handlers or f.nregs > self.most or len(f.code) > 4 * LONGEST:
            return -1
        code = Code(f)
        code.decode()
        n = 0
        for s in code.starts:
            if self.ends_in_raise(code, s):
                continue
            for pc in code.block(s):
                n += 1
                op = f.code[pc] & 255
                if op == CALL or op == CALLV:
                    to = self.callee(f, pc, known.get(name, []))
                    if not to and known.get(name) and known[name][pc] and known[name][pc][f.code[pc] >> 8 & 255] >= 0:
                        t = self.k.all[known[name][pc][f.code[pc] >> 8 & 255]]
                        if self.told_apart(t, f.code[pc + 1]):  # (this call stays one)
                            continue
                    if not to or to in self.under_way or to not in self.image.functions or self.image.functions[to].code[0] & 255 == GEN:
                        return -1
                    more = self.length(to, known)
                    n += more if 0 <= more <= LONGEST else CALLS
                elif op == CALLN and not self.quiet(self.image.natives[f.code[pc + 1]]):
                    return -1
                elif op not in [RET, RET0] and not self.allowed[op]:
                    return -1
        return n

    def cases(self, func: Func, pc: int, known: list[list[int]], types: dict[str, list[list[int]]], shift: int) -> list[tuple[int, str]]:
        """The classes, by their numbers, whose methods go in at a call, each for its objects."""
        out: list[tuple[int, str]] = []
        if func.code[pc] & 255 != CALLV or not known or not known[pc] or known[pc][func.code[pc] >> 8 & 255] < 0:
            return out
        t = self.k.all[known[pc][func.code[pc] >> 8 & 255]]
        some = self.told_apart(t, func.code[pc + 1])
        total = 0
        first = self.image.functions[some[0][1]] if some else func
        for number, name in some:
            f = self.image.functions[name]
            n = self.length(name, types)
            if n < 0 or n > LONGEST_CASE or total + n > CASES or f.params[1:] != first.params[1:] or f.result != first.result or f.params[0] < 0 or shift + f.nregs > self.most:
                continue
            if name not in [x for _, x in out]:
                total += n
            out.append((number, name))
        return out

    def calls_itself(self, func: Func, sites: list[int], types: list[list[int]]) -> bool:
        """Whether its body goes in where it calls itself: a short one, at few places."""
        code = Code(func)
        code.decode()
        n = sum([len(code.block(s)) for s in code.starts if not self.ends_in_raise(code, s)])
        return not func.handlers and n <= ITSELF and 0 < len([pc for pc in sites if self.callee(func, pc, types) == func.name]) <= 3

    def put(self, func: Func, sites: list[int], types: dict[str, list[list[int]]]) -> Func:
        """The function with bodies in place of these calls, where they can go in; `types`: of every function that is asked for."""
        out = Func(func.name, func.nregs, func.params, func.result, list(func.code), func.lines, func.handlers, func.declared)
        out.yields = func.yields
        todo = [(pc, -1) for pc in reversed(sites)]
        itself = self.calls_itself(func, sites, types[func.name])
        while todo:
            pc, parent = todo.pop()
            inside = func if parent < 0 else self.image.functions[out.regions[parent].name]
            own = pc if parent < 0 else pc - out.regions[parent].start
            name = self.callee(inside, own, types[inside.name])
            depth = 1
            up = parent
            opened = [func.name]
            while up >= 0:
                depth += 1
                opened.append(out.regions[up].name)
                up = out.regions[up].parent
            if not name and inside.name in types and depth <= DEEPEST:
                base = out.code[pc] >> 8 & 255
                bodies: dict[str, int] = {}
                for number, to in self.cases(inside, own, types[inside.name], types, base):
                    # (not a function within itself: each time it would bring the others again)
                    if to in opened or len(out.code) - len(func.code) > MOST_WORDS:
                        continue
                    if to not in bodies:
                        bodies[to] = len(out.regions)
                        self.region(out, pc, parent, self.image.functions[to], base, True)
                        todo += self.calls_in(out, bodies[to])
                    if pc not in out.cases:
                        out.cases[pc] = []
                    out.cases[pc].append((number, bodies[to]))
            if not name or not 0 <= self.length(name, types) <= LONGEST and not (itself and parent < 0 and name == func.name):
                continue
            f = self.image.functions[name]
            shift = out.code[pc] >> 8 & 255
            if depth > DEEPEST or shift + f.nregs > self.most:
                continue
            self.region(out, pc, parent, f, shift)
            todo += self.calls_in(out, len(out.regions) - 1)
        return out

    def calls_in(self, out: Func, here: int) -> list[tuple[int, int]]:
        """The calls in a body that was put in, the last first."""
        code = Code(self.image.functions[out.regions[here].name])
        code.decode()
        calls: list[tuple[int, int]] = []
        for s in code.starts:
            if not self.ends_in_raise(code, s):
                calls += [(out.regions[here].start + p, here) for p in code.block(s) if code.f.code[p] & 255 in [CALL, CALLV]]
        calls.reverse()
        return calls

    def region(self, out: Func, pc: int, parent: int, f: Func, shift: int, case: bool = False) -> None:
        """`case`: the call stays, for the objects of other classes."""
        start = len(out.code)
        back = pc + 2
        slot = out.code[pc + 1] if out.code[pc] & 255 == CALLV else -1
        code = Code(f)
        code.decode()
        words = list(f.code)
        stubs: list[int] = []
        n = len(words)
        for s in code.starts:
            if self.ends_in_raise(code, s):
                words[s] = HALT
                continue
            for p in code.block(s):
                op, a, _, _ = code.parts(p)
                if op == RET or op == RET0:
                    at = n + len(stubs)
                    stubs.append(MOV | shift << 8 | (shift + a) << 16 if op == RET else LOADNIL | shift << 8)
                    stubs.append(jump_to(start + at + 1, back))
                    words[p] = jump_to(p, at)
                else:
                    words[p] = moved(words[p], shift)
        if not case:
            out.code[pc] = INTO | shift << 8 | len(f.params) << 16 | (1 << 24 if slot >= 0 else 0)
            out.code[pc + 1] = start
        out.code += words + stubs
        out.nregs = max(out.nregs, shift + f.nregs)
        out.regions.append(Region(start, start + n, f.name, self.image.places[f.name], parent, pc, shift, f.nregs, f.params, f.result, f.declared, start + n + len(stubs), slot))


def jump_to(pc: int, to: int) -> int:
    return JMP | (to - pc - 1 + 32768) << 16
