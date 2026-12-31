# SPDX-License-Identifier: MIT
"""An EXPERIMENT (docs/design/bytecode-opt.md): a register VM's image with small functions put in the place of their
calls, and with objects that stay in one function as registers.

    python tools/vm_shrink/shrink.py IN.shbc -o OUT.shbc [--no-inline] [--no-objects] [--no-clean] [--all] [--stats]

It reads an image and writes one that any shvm runs: a prototype of what vmgen.ml would do to a function's code.
--all also takes in functions that may raise, whose frame a traceback then lacks: to measure with only.
"""
from __future__ import annotations

import argparse
import struct
import sys
from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent.parent / "tests"))
import image_listing as il  # noqa: E402

NO = {n: i for i, n in enumerate(il.OPS)}
SHORT = {"JMP", "JT", "JF", "LOOP"}
WIDE = {"JFEQI", "JFNEI", "JFLTI", "JFLEI", "JFGTI", "JFGEI", "JFEQF", "JFNEF", "JFLTF", "JFLEF", "JFGTF", "JFGEF", "FORLT", "FORGT"}
BX = {"LOADK", "LOADI", "GETG", "SETG", "NEW"} | SHORT
CALLS = {"CALL", "CALLV", "CALLM", "CALLF"}
ENDS = {"RET", "RET0", "RAISE", "RERAISE", "JMP", "LOOP", "HALT"}
# what an instruction reads and writes, by its operands (docs of opcodes.def)
BC = set("""ADDI SUBI MULI FDIVI MODI POWI BAND BOR BXOR SHL SHR ADDF SUBF MULF DIVF FDIVF MODF POWF DIVI EQI NEI LTI LEI GTI GEI EQF NEF LTF LEF GTF GEF
 EQS NES LTS LES GTS GES CMPIF EQT IS LGET LGETI LGETF LGETB LGETR LGETV LIN DGET DIN SGET CONCAT STRMUL SIN ORD LFIND DYN2""".split())
B = set("""MOV NEGI INVI NEGF I2F NOT GETF LLEN DLEN DKEYS DVALUES DITEMS TGET STRLEN REPR FIXED TRUTH EXCSTR F2I PARSEI PARSEF ABSI ABSF ISINST BIND BINDV
 BOX ANYIS UNBOX DYNTO GETFC TOSTR""".split())
NONE = {"LOADK", "LOADI", "LOADNIL", "LOADB", "GETG", "NEW", "NEWDICT"}
AB_NO = {"LAPPEND", "LAPPENDI", "LAPPENDF", "LAPPENDB", "LAPPENDR", "LAPPENDV", "DDEL", "CHECK"}
ABC_NO = {"LSET", "LSETI", "LSETF", "LSETB", "LSETR", "LSETV", "DSET"}
# cannot raise, and has no effect but its result
PURE = set("""MOV LOADK LOADI LOADNIL LOADB GETG NEW GETF ADDI SUBI MULI BAND BOR BXOR NEGI INVI ABSI ADDF SUBF MULF NEGF ABSF EQI NEI LTI LEI GTI GEI EQF NEF LTF LEF GTF GEF
 CMPIF NOT IS TGET LLEN STRLEN NEWTUP ISINST EQS NES LTS LES GTS GES""".split())
SAFE = PURE | {"SETF", "SETFS", "SETG", "JMP", "JT", "JF", "RET", "RET0", "NOP"} | WIDE - {"FORLT", "FORGT"}
DYN_CALLS: set[int] = set()


class Give(Exception):
    pass


@dataclass(eq=False)
class Ins:
    op: str
    a: int = 0
    b: int = 0
    c: int = 0
    bx: int = 0
    words: list[int] = field(default_factory=list)
    to: "Ins | None" = None
    line: int = 0

    def copy(self) -> "Ins":
        return Ins(self.op, self.a, self.b, self.c, self.bx, list(self.words), self.to, self.line)

    def window(self) -> tuple[int, int] | None:
        """the registers read as one run: the first, how many"""
        o = self.op
        if o in ("CALL", "CALLV", "CALLM", "CALLN"):
            return self.a, self.b
        if o == "CALLF":
            return self.a, self.b + 1
        if o == "PRINT":
            return self.a, self.b + (2 if self.c & 2 else 0)
        if o in ("DYN", "NEWLIST", "NEWTUP", "JOIN", "FUNC"):
            return self.b, self.c
        if o in ("SLICE", "LSLICE"):
            return self.c, 2
        return None

    def clobbers(self) -> int | None:
        """a callee's frame lies over the registers from here on"""
        if self.op in CALLS:
            return self.a
        if self.op == "DYN" and self.words[0] & 255 in DYN_CALLS:
            return self.b
        return None

    def uses(self) -> list[int]:
        o = self.op
        if o in BC:
            return [self.b, self.c]
        if o in B:
            return [self.b]
        if o in NONE or o in ("NOP", "JMP", "LOOP", "RET0", "HALT"):
            return []
        if o in SHORT or o in ("SETG", "RET", "RAISE", "RERAISE", "NOTNONE"):
            return [self.a]
        if o in ("FORLT", "FORGT") or o in ABC_NO:
            return [self.a, self.b, self.c]
        if o in WIDE or o in AB_NO:
            return [self.a, self.b]
        if o in ("SETF", "SETFS"):
            return [self.a, self.c]
        if o == "NEWEXC":
            return [self.b] if self.c else []
        w = self.window()
        if w is None:
            raise Give("no rule for " + o)
        return list(range(w[0], w[0] + w[1])) + ([self.b] if o in ("SLICE", "LSLICE") else [])

    def defines(self) -> int | None:
        o = self.op
        if o in BC or o in B or o in NONE or o in CALLS or o in ("FORLT", "FORGT", "CALLN", "DYN", "NEWLIST", "NEWTUP", "JOIN", "FUNC", "SLICE", "LSLICE", "NEWEXC"):
            return self.a
        return None

    def rename(self, f, defs: bool = True) -> None:  # type: ignore[no-untyped-def]
        """each register r becomes f(r), where the operand is one"""
        o = self.op
        d = self.defines() is not None
        ua = o not in ("NOP", "JMP", "LOOP", "RET0", "HALT")
        if o in BC or o in ("FORLT", "FORGT") or o in ABC_NO or o in ("SLICE", "LSLICE"):
            self.b, self.c = f(self.b), f(self.c)
        elif o in B or o in WIDE or o in AB_NO or o in ("DYN", "NEWLIST", "NEWTUP", "JOIN", "FUNC") or (o == "NEWEXC" and self.c):
            self.b = f(self.b)
        elif o in ("SETF", "SETFS"):
            self.c = f(self.c)
        if ua and (defs or not d):
            self.a = f(self.a)


@dataclass
class Fn:
    f: il.Func
    head: bytes          # the record up to its register count
    mid: bytes           # from there to the size of its code
    lines: list[tuple[int, int]]
    code: list[Ins]
    nregs: int
    handlers: list[list[object]]    # start, end, target (Ins; the end may be None), class, register
    rtypes: dict[int, int]
    state: int = 0       # 0 as read, 1 being done, 2 done
    raises: bool = False


def decode(f: il.Func, lines: list[tuple[int, int]]) -> tuple[list[Ins], list[list[object]]]:
    at: dict[int, Ins] = {}
    code, jumps = [], []
    pc, k, line = 0, 0, 0
    while pc < len(f.code):
        while k < len(lines) and lines[k][0] <= pc:
            line = lines[k][1]
            k += 1
        w = f.code[pc]
        op = il.OPS[w & 255]
        n = 2 if op in il.TWO_WORDS else 1 if op in il.ONE_WORD else 0
        i = Ins(op, w >> 8 & 255, 0, 0, 0, f.code[pc + 1:pc + 1 + n], None, line)
        if op in BX:
            i.bx = w >> 16
        else:
            i.b, i.c = w >> 16 & 255, w >> 24
        at[pc] = i
        code.append(i)
        pc += 1 + n
        if op in SHORT:
            jumps.append((i, pc + i.bx - 32768))
        elif op in WIDE:
            jumps.append((i, pc + (i.words[0] - (1 << 32) if i.words[0] >> 31 else i.words[0])))
    for i, t in jumps:
        i.to = at[t]
    return code, [[at[s], at.get(e), at[t], k_, r] for s, e, t, k_, r in f.handlers]


def encode(fn: Fn) -> tuple[list[int], list[tuple[int, int]], list[tuple[int, int, int, int, int]]]:
    at: dict[int, int] = {}
    pc = 0
    for i in fn.code:
        at[id(i)] = pc
        pc += 1 + len(i.words)
    out: list[int] = []
    lines: list[tuple[int, int]] = []
    for i in fn.code:
        here = at[id(i)]
        after = here + 1 + len(i.words)
        if not lines or lines[-1][1] != i.line:
            lines.append((here, i.line))
        if i.op in SHORT:
            assert i.to is not None
            i.bx = at[id(i.to)] - after + 32768
            if not 0 <= i.bx < 65536:
                raise Give("a long jump")
        elif i.op in WIDE:
            assert i.to is not None
            i.words[0] = (at[id(i.to)] - after) & 0xFFFFFFFF
        if max(i.a, i.b, i.c) > 255:
            raise Give("registers")
        out += [NO[i.op] | i.a << 8 | (i.bx << 16 if i.op in BX else i.b << 16 | i.c << 24), *i.words]
    return out, lines, [(at[id(s)], at[id(e)] if e is not None else pc, at[id(t)], k, r) for s, e, t, k, r in fn.handlers]  # type: ignore[misc]


# -- the flow of a function ---------------------------------------------------------------------------------

class Flow:
    """its blocks and what is live"""

    def __init__(self, fn: Fn, pin: bool = True) -> None:
        self.fn = fn
        code = fn.code
        self.index = {id(i): k for k, i in enumerate(code)}
        lead = {0}
        for k, i in enumerate(code):
            if i.to is not None:
                lead.add(self.index[id(i.to)])
            if i.to is not None or i.op in ENDS:
                lead.add(k + 1)
        for s, e, t, _, _ in fn.handlers:
            lead |= {self.index[id(s)], self.index[id(t)]} | ({self.index[id(e)]} if e is not None else set())
        starts = sorted(x for x in lead if x < len(code))
        self.blocks = [(s, e) for s, e in zip(starts, starts[1:] + [len(code)])]
        of = {s: b for b, (s, _) in enumerate(self.blocks)}
        self.of = of
        self.succ: list[list[int]] = []
        self.throws: list[list[tuple[int, int]]] = []
        for s, e in self.blocks:
            last = code[e - 1]
            out = [of[self.index[id(last.to)]]] if last.to is not None else []
            if last.op not in ENDS and e < len(code):
                out.append(of[e])
            self.succ.append(out)
            self.throws.append([(of[self.index[id(t)]], int(r)) for hs, he, t, _, r in fn.handlers  # type: ignore[call-overload]
                                if self.index[id(hs)] <= s and (he is None or s < self.index[id(he)])])
        self.pred: list[list[int]] = [[] for _ in self.blocks]
        for b, out in enumerate(self.succ):
            for t in out:
                self.pred[t].append(b)
        # live registers, at the blocks' starts
        self.live_in: list[set[int]] = [set() for _ in self.blocks]
        changed = True
        while changed:
            changed = False
            for b in range(len(self.blocks) - 1, -1, -1):
                live = self.at_end(b)
                s, e = self.blocks[b]
                for k in range(e - 1, s - 1, -1):
                    self.back(code[k], live, b)
                if live != self.live_in[b]:
                    self.live_in[b] = live
                    changed = True

    def thrown(self, b: int) -> set[int]:
        out: set[int] = set()
        for t, r in self.throws[b]:
            out |= self.live_in[t] - {r}
        return out

    def at_end(self, b: int) -> set[int]:
        live: set[int] = set()
        for t in self.succ[b]:
            live |= self.live_in[t]
        return live | self.thrown(b)

    def back(self, i: Ins, live: set[int], b: int) -> None:
        d = i.defines()
        if d is not None:
            live.discard(d)
        k = i.clobbers()
        if k is not None:
            for r in [r for r in live if k <= r < 1000]:
                live.discard(r)
        live.update(i.uses())
        if i.op == "TOSTR":   # (what a print() after it has converted is read where it raises)
            live.update(range(self.fn.nregs))
        if self.throws[b]:
            live |= self.thrown(b)


def reach(fn: Fn) -> None:
    """code that nothing reaches goes, and jumps to the next instruction"""
    index = {id(i): k for k, i in enumerate(fn.code)}
    seen: set[int] = set()
    work = [0]
    while work:
        k = work.pop()
        while k < len(fn.code) and k not in seen:
            seen.add(k)
            i = fn.code[k]
            for s, e, t, _, _ in fn.handlers:
                if index[id(s)] <= k and (e is None or k < index[id(e)]):
                    work.append(index[id(t)])
            if i.to is not None:
                work.append(index[id(i.to)])
            if i.op in ENDS:
                break
            k += 1
    keep = [k in seen for k in range(len(fn.code))]
    for h in fn.handlers:   # (their ends stand)
        for x in h[:3]:
            if x is not None and not keep[index[id(x)]]:
                assert isinstance(x, Ins)
                keep[index[id(x)]] = True
                x.op, x.a, x.b, x.c, x.bx, x.words, x.to = "NOP", 0, 0, 0, 0, [], None
    drop(fn, keep)


def drop(fn: Fn, keep: list[bool]) -> None:
    """instructions go; what jumped to one goes to the next that stays"""
    nxt: list[Ins | None] = [None] * (len(fn.code) + 1)
    index = {id(i): k for k, i in enumerate(fn.code)}
    for k in range(len(fn.code) - 1, -1, -1):
        nxt[k] = fn.code[k] if keep[k] else nxt[k + 1]
    for k, i in enumerate(fn.code):
        if keep[k] and i.to is not None:
            t = nxt[index[id(i.to)]]
            if t is None:
                raise Give("a jump past the end")
            i.to = t
    hs = []
    for s, e, t, c, r in fn.handlers:
        ns, ne, nt = nxt[index[id(s)]], nxt[index[id(e)]] if e is not None else None, nxt[index[id(t)]]
        if ns is not None and nt is not None and ns is not ne:
            hs.append([ns, ne, nt, c, r])
    fn.handlers = hs
    fn.code = [i for k, i in enumerate(fn.code) if keep[k]]


# -- the passes ---------------------------------------------------------------------------------------------

class Shrink:
    def __init__(self, im: il.Image, fns: dict[str, Fn], a: argparse.Namespace) -> None:
        self.im, self.fns, self.a = im, fns, a
        self.count: dict[str, int] = defaultdict(int)
        self.virtual = 1000
        self.vtypes: dict[int, int] = {}
        self.classes = {c[0]: c for c in im.classes}

    def safe(self, fn: Fn) -> bool:
        """nothing in it raises, calls or loops"""
        index = {id(i): k for k, i in enumerate(fn.code)}
        const: dict[int, bool] = {}
        targets = {id(i.to) for i in fn.code if i.to is not None}
        for k, i in enumerate(fn.code):
            if id(i) in targets:
                const.clear()
            if i.to is not None and index[id(i.to)] <= k:
                return False
            if i.op in ("GEN", "YIELD", "RESUME", "HALT", "RERAISE", "TOSTR", "PRINT"):
                return False
            if not self.a.all:
                divides = i.op in ("DIVF", "MODI", "FDIVI", "FDIVF", "MODF", "SHL", "SHR") and const.get(i.c, False)
                box = i.op == "BOX" and self.im.types[i.words[0]][0] in ("int", "float", "bool", "class")
                if i.op not in SAFE and not divides and not box:
                    self.count["refused: " + i.op] += 1
                    return False
            d = i.defines()
            if d is not None:
                const[d] = (i.op == "LOADI" and i.bx > 32768) or (i.op == "LOADK" and isinstance(self.im.consts[i.bx], (int, float)) and self.im.consts[i.bx] > 0)  # type: ignore[operator]
        return True

    def optimise(self, name: str) -> Fn:
        fn = self.fns[name]
        if fn.state:
            return fn
        fn.state = 1
        self.count["functions"] += 1
        was = (fn.code, fn.handlers, fn.nregs, fn.rtypes)
        saved = decode(fn.f, fn.lines)
        try:
            if any(i.op in ("GEN", "YIELD", "RESUME") for i in fn.code):
                raise Give("a generator")
            changed = False
            if not self.a.no_inline:
                changed |= self.inline(name, fn)
            reach(fn)
            if not self.a.no_objects:
                changed |= self.objects(fn)
            if changed or not self.a.no_clean:
                self.clean(fn)
            self.place(fn)
            encode(fn)
        except Give as e:
            self.count["given up: " + str(e)] += 1
            fn.code, fn.handlers = saved
            fn.nregs, fn.rtypes = was[2], dict(fn.f.rtypes)
        fn.state = 2
        return fn

    def inline(self, name: str, fn: Fn) -> bool:
        out: list[Ins] = []
        changed = False
        for i in fn.code:
            out.append(i)
            if i.op in CALLS:
                self.count["calls: " + i.op] += 1
            if i.op != "CALL":
                continue
            callee = self.fns.get(self.im.funcrefs[i.words[0]])
            if callee is None:
                continue
            g = self.optimise(callee.f.name)
            if g.state != 2 or len(g.code) > self.a.limit or len(out) > 3000 or g.handlers or i.b != g.f.nparams or i.a + g.nregs > 250:
                continue
            if any(i.a <= r < i.a + g.nregs for r in fn.rtypes) or not self.safe(g):
                continue
            self.count["calls taken in"] += 1
            changed = True
            entry = Flow(g).live_in[0]
            body = [Ins("LOADNIL", i.a + r, line=i.line) for r in sorted(entry) if r >= g.f.nparams]
            copies = {id(x): x.copy() for x in g.code}
            end = Ins("NOP", line=i.line)
            for x in g.code:
                y = copies[id(x)]
                if x.to is not None:
                    y.to = copies[id(x.to)]
                y.line = i.line
                y.rename(lambda r: r + i.a)   # noqa: B023
                if x.op == "RET":
                    y.op, y.b, y.a = "MOV", y.a, i.a
                    body += [y, Ins("JMP", to=end, line=i.line)]
                elif x.op == "RET0":
                    y.op, y.a = "LOADNIL", i.a
                    body += [y, Ins("JMP", to=end, line=i.line)]
                else:
                    body.append(y)
            fn.nregs = max(fn.nregs, i.a + g.nregs)
            i.op, i.a, i.b, i.c, i.words = "NOP", 0, 0, 0, []
            out += [*body, end]
        fn.code = out
        return changed

    # Objects that do not leave the function: SSA of the registers, only to see which object an instruction works on
    def objects(self, fn: Fn) -> bool:
        self.count["NEW"] += sum(i.op == "NEW" for i in fn.code)
        any_ = False
        for _ in range(12):
            if not any(i.op in ("NEW", "NEWTUP") for i in fn.code) or not self.objects_once(fn):
                break
            any_ = True
            self.clean(fn)
        self.count["NEW left"] += sum(i.op == "NEW" for i in fn.code)
        return any_

    def objects_once(self, fn: Fn) -> bool:
        fl = Flow(fn)
        code = fn.code
        nb = len(fl.blocks)
        phis: list[dict[int, int]] = [{} for _ in range(nb)]
        args: dict[int, list[tuple[int, int]]] = {}     # a phi's, by the block it comes from
        where: dict[int, int] = {}
        made: dict[int, Ins] = {}
        fresh = [0]
        UNKNOWN = -1

        def new() -> int:
            fresh[0] += 1
            return fresh[0]
        handler = {b for t in fl.throws for b, _ in t}
        entry = {b: {r: UNKNOWN for r in fl.live_in[b]} for b in range(nb)}
        for b in range(nb):
            if len(fl.pred[b]) == 0 or b in handler or b == 0:
                continue
            for r in fl.live_in[b]:
                phis[b][r] = p = new()
                args[p] = []
                where[p] = b
                entry[b][r] = p
        used: list[tuple[int, Ins, str, int]] = []    # (value, by, as what, block)
        val: dict[tuple[int, str], int] = {}
        for b, (s, e) in enumerate(fl.blocks):
            env = dict(entry[b])
            thrown = fl.thrown(b)
            for k in range(s, e):
                i = code[k]
                base = {"GETF": i.b, "TGET": i.b, "SETF": i.a, "NOTNONE": i.a}.get(i.op)
                if i.op == "MOV":
                    env[i.a] = env.get(i.b, UNKNOWN)
                    val[id(i), "mov"] = env[i.a]
                    if thrown:
                        used += [(env.get(r, UNKNOWN), i, "thrown", b) for r in thrown]
                    continue
                if base is not None:
                    val[id(i), "base"] = env.get(base, UNKNOWN)
                    used.append((env.get(base, UNKNOWN), i, "base", b))
                rest = i.uses()
                if base is not None:
                    rest.remove(base)
                used += [(env.get(r, UNKNOWN), i, "use", b) for r in rest]
                if i.op == "TOSTR":
                    used += [(v, i, "use", b) for v in env.values()]
                used += [(env.get(r, UNKNOWN), i, "thrown", b) for r in thrown]
                c = i.clobbers()
                if c is not None:
                    for r in [r for r in env if r >= c and r < 1000]:
                        env[r] = UNKNOWN
                d = i.defines()
                if d is not None:
                    env[d] = UNKNOWN
                    if i.op in ("NEW", "NEWTUP"):
                        env[d] = v = new()
                        made[v] = i
            for t in fl.succ[b]:
                for r, p in phis[t].items():
                    args[p].append((b, env.get(r, UNKNOWN)))
        # phis of one value
        same: dict[int, int] = {}

        def find(v: int) -> int:
            while v in same:
                v = same[v]
            return v
        changed = True
        while changed:
            changed = False
            for p in args:
                if p in same:
                    continue
                vs = {find(v) for _, v in args[p]} - {p}
                if len(vs) == 1 and UNKNOWN not in vs:
                    same[p] = vs.pop()
                    changed = True
        live_phis = [p for p in args if p not in same]
        # what meets in phis is one group
        group: dict[int, int] = {}

        def root(v: int) -> int:
            while group.get(v, v) != v:
                v = group[v]
            return v
        for p in live_phis:
            for _, v in args[p]:
                v = find(v)
                if v != UNKNOWN and v != p:
                    group[root(v)] = root(p)
        bad: set[int] = set()

        def kind(i: Ins) -> tuple[object, ...]:
            return ("NEW", i.bx) if i.op == "NEW" else ("NEWTUP", i.words[0], i.c)
        kinds: dict[int, set[tuple[object, ...]]] = defaultdict(set)
        for v, i in made.items():
            kinds[root(v)].add(kind(i))
            if i.op == "NEW":
                c = self.classes.get(self.im.classrefs[i.bx])
                if c is None or any(n == "<set>" for n, _ in c[2]):
                    bad.add(root(v))
        for p in live_phis:
            if any(find(v) == UNKNOWN for _, v in args[p]):
                bad.add(root(p))
            if any(find(v) != p and find(v) in args and where[find(v)] == where[p] for _, v in args[p]):
                bad.add(root(p))   # (two that change places)
        sets: dict[int, list[Ins]] = defaultdict(list)
        why: dict[int, str] = {}
        for v, i, how, _ in used:
            v = find(v)
            if v == UNKNOWN:
                continue
            if how != "base":
                bad.add(root(v))
                why.setdefault(root(v), i.op if how == "use" else "a handler")
            elif i.op == "SETF":
                sets[v].append(i)
        # one name's store must not be another's: no store after an object has met others in a phi
        for v, ins in sets.items():
            if v in args:
                bad.add(root(v))
                why.setdefault(root(v), "a store after a phi")
                continue
            work = [s for p in live_phis for s, x in args[p] if find(x) == v]
            work = [t for b in work for t in fl.succ[b]]
            seen: set[int] = set()
            stores = {id(i) for i in ins}
            while work:
                b = work.pop()
                if b in seen:
                    continue
                seen.add(b)
                for k in range(*fl.blocks[b]):
                    if code[k] is made[v]:
                        break
                    if id(code[k]) in stores:
                        bad.add(root(v))
                        why.setdefault(root(v), "a store after a phi")
                else:
                    work += fl.succ[b]
        good = {root(v) for v in made} - bad
        good = {g for g in good if len(kinds[g]) == 1}
        self.why = {self.im.classrefs[made[v].bx] + ": " + why.get(root(v), "?"): 1 for v in made if root(v) in bad and made[v].op == "NEW"}
        if not good:
            return False
        members = [v for v in [*made, *live_phis] if root(v) in good]
        width: dict[int, int] = defaultdict(int)
        for v in members:
            k_ = next(iter(kinds[root(v)]))
            if k_[0] == "NEWTUP":
                width[root(v)] = int(k_[2])  # type: ignore[call-overload]
        for v, i, how, _ in used:
            if find(v) in members and how == "base" and i.op != "NOTNONE":
                width[root(find(v))] = max(width[root(find(v))], (i.b if i.op == "SETF" else i.c) + 1)
        regs: dict[int, list[int]] = {}
        for v in members:
            k_ = next(iter(kinds[root(v)]))
            cls = self.classes[self.im.classrefs[int(k_[1])]] if k_[0] == "NEW" else None  # type: ignore[call-overload]
            regs[v] = []
            for n in range(width[root(v)]):
                self.virtual += 1
                regs[v].append(self.virtual)
                if cls is not None and n < len(cls[2]):
                    self.vtypes[self.virtual] = cls[2][n][1]
        self.count["objects not made"] += sum(1 for v in made if root(v) in good and made[v].op == "NEW")
        self.count["tuples not made"] += sum(1 for v in made if root(v) in good and made[v].op == "NEWTUP")
        before: dict[int, list[Ins]] = defaultdict(list)
        after: dict[int, list[Ins]] = defaultdict(list)
        kill: set[int] = set()
        for v, i in made.items():
            if root(v) in good:
                if i.op == "NEWTUP":
                    before[id(i)] += [Ins("MOV", regs[v][n], i.b + n, line=i.line) for n in range(i.c)]
                else:
                    before[id(i)] += [Ins("LOADNIL", r, line=i.line) for r in regs[v]]
                kill.add(id(i))
        for v, i, how, _ in used:
            v = find(v)
            if v not in regs or how != "base":
                continue
            if i.op == "SETF":
                before[id(i)].append(Ins("MOV", regs[v][i.b], i.c, line=i.line))
            elif i.op in ("GETF", "TGET"):
                before[id(i)].append(Ins("MOV", i.a, regs[v][i.c], line=i.line))
            kill.add(id(i))
        for i in code:
            if i.op == "MOV" and find(val.get((id(i), "mov"), UNKNOWN)) in regs:
                kill.add(id(i))
        # the ways into a phi
        edges: dict[tuple[int, int], list[Ins]] = defaultdict(list)
        for p in live_phis:
            if p in regs:
                for b, v in args[p]:
                    v = find(v)
                    if v != p:
                        edges[b, where[p]] += [Ins("MOV", x, y) for x, y in zip(regs[p], regs[v])]
        heads: dict[int, list[tuple[Ins, list[Ins]]]] = defaultdict(list)
        for (b, t), moves in edges.items():
            s, e = fl.blocks[b]
            last, first = code[e - 1], code[fl.blocks[t][0]]
            for m in moves:
                m.line = last.line
            if len(fl.succ[b]) == 1:
                (before if last.to is not None else after)[id(last)] += moves
            elif len(set(fl.succ[b])) == 1:
                raise Give("a branch to one place")
            elif last.to is first:
                heads[id(first)].append((last, moves))
            else:
                after[id(last)] += moves
        out: list[Ins] = []
        tail: list[Ins] = []
        for k, i in enumerate(code):
            ways = heads.get(id(i), [])
            if ways:
                back = [w for w in ways if fl.index[id(w[0])] >= k]
                if back:   # (right before the head: a round costs no jump more)
                    if out and out[-1].op not in ENDS:
                        out.append(Ins("JMP", to=i, line=i.line))
                    jump, moves = back[0]
                    out += moves
                    jump.to = moves[0]
                for jump, moves in ways:
                    if not back or jump is not back[0][0]:
                        tail += [*moves, Ins("JMP" if fl.index[id(jump)] < k else "LOOP", to=i, line=jump.line)]
                        jump.to = moves[0]
            pre = before.get(id(i), [])
            post = after.get(id(i), [])
            if id(i) in kill:
                i.op, i.a, i.b, i.c, i.bx, i.words = "NOP", 0, 0, 0, 0, []
                out += [i, *pre, *post]
            elif pre:   # (what jumps here does the moves too)
                me = i.copy()
                i.op, i.a, i.b, i.c, i.bx, i.words, i.to = "NOP", 0, 0, 0, 0, [], None
                out += [i, *pre, me, *post]
            else:
                out += [i, *post]
        fn.code = out + tail
        return True

    def clean(self, fn: Fn) -> None:
        """moves passed on, results written where they are wanted, dead instructions dropped"""
        for _ in range(8):
            size = len(fn.code)
            before = [(i.op, i.a, i.b, i.c) for i in fn.code]
            reach(fn)
            fl = Flow(fn)
            for b, (s, e) in enumerate(fl.blocks):
                copy: dict[int, int] = {}
                for k in range(s, e):
                    i = fn.code[k]
                    w = i.window()
                    if w is None:
                        d0 = i.defines()
                        a0 = i.a
                        i.rename(lambda r: copy.get(r, r), defs=False)   # noqa: B023
                        if d0 is not None:
                            i.a = a0
                    elif i.op in ("SLICE", "LSLICE"):
                        i.b = copy.get(i.b, i.b)
                    d = i.defines()
                    c = i.clobbers()
                    if i.op == "CALLN":
                        c = i.a
                    gone = {d} if d is not None else set()
                    for x in [x for x, y in copy.items() if x in gone or y in gone or (c is not None and (c <= x < 1000 or c <= y < 1000))]:
                        del copy[x]
                    if i.op == "MOV" and i.a != i.b:
                        copy[i.a] = i.b
            # dead ones, and a result moved at once
            fl = Flow(fn)
            keep = [True] * len(fn.code)
            for b, (s, e) in enumerate(fl.blocks):
                live = fl.at_end(b)
                dead_after: dict[int, set[int]] = {}
                for k in range(e - 1, s - 1, -1):
                    i = fn.code[k]
                    d = i.defines()
                    if (i.op in PURE and d not in live) or i.op == "NOP" or (i.op == "MOV" and i.a == i.b) or (i.op == "JMP" and k + 1 < len(fn.code) and i.to is fn.code[k + 1]):
                        keep[k] = False
                        continue
                    dead_after[k] = set(live)
                    fl.back(i, live, b)
                last: dict[int, int] = {}      # by register: what wrote it, with nothing read or written of it since
                for k in range(s, e):
                    if not keep[k]:
                        continue
                    i = fn.code[k]
                    if i.op == "MOV" and i.b in last and i.b not in dead_after[k] and not fl.throws[b]:
                        j = last[i.b]
                        x = fn.code[j]
                        between = [fn.code[m] for m in range(j + 1, k) if keep[m]]
                        if x.window() is None and x.op not in WIDE and all(i.a not in y.uses() and y.defines() != i.a and (y.clobbers() is None) and y.op != "CALLN" for y in between):
                            x.a = i.a
                            keep[k] = False
                            last.pop(i.b)
                            last[i.a] = j
                            continue
                    for r in i.uses():
                        last.pop(r, None)
                    d = i.defines()
                    if i.clobbers() is not None:
                        last.clear()
                    if d is not None:
                        last[d] = k
            for h in fn.handlers:
                pass
            drop(fn, keep)
            if len(fn.code) == size and before == [(i.op, i.a, i.b, i.c) for i in fn.code]:
                break

    def place(self, fn: Fn) -> None:
        """the fields' registers get numbers, under every callee's frame"""
        virtual = sorted({r for i in fn.code for r in [*i.uses(), *([i.defines()] if i.defines() is not None else [])] if r is not None and r >= 1000})
        used = max([0, *(r + 1 for i in fn.code for r in [*i.uses(), i.defines() if i.defines() is not None else 0] if r is not None and r < 1000), *(int(h[4]) + 1 for h in fn.handlers), fn.f.nparams])  # type: ignore[call-overload]
        used = max([used, *(r + 1 for r in fn.rtypes)])
        if not virtual:
            fn.nregs = used
            return
        fl = Flow(fn)
        meets: dict[int, set[int]] = {v: set() for v in virtual}
        for b, (s, e) in enumerate(fl.blocks):
            live = fl.at_end(b)
            for k in range(e - 1, s - 1, -1):
                i = fn.code[k]
                d = i.defines()
                if d is not None and d >= 1000:
                    for r in live:
                        if r >= 1000 and r != d and not (i.op == "MOV" and i.b == r):
                            meets[d].add(r)
                            meets[r].add(d)
                fl.back(i, live, b)
        if any(r >= 1000 for r in fl.live_in[0]):
            raise Give("a field read before it is written")
        at: dict[int, int] = {}
        for v in virtual:
            taken = {at[u] for u in meets[v] if u in at}
            taken |= {at[u] for u in at if self.vtypes.get(u) != self.vtypes.get(v)}
            at[v] = next(n for n in range(10000) if n not in taken)
        n = max(at.values()) + 1
        base = min([used, *(c for i in fn.code if (c := i.clobbers()) is not None)])
        if base < fn.f.nparams:
            raise Give("a call over the parameters")
        for i in fn.code:
            w = i.window()
            if w is not None and w[1] > 0 and w[0] < base < w[0] + w[1]:
                raise Give("a window across the fields")
        if used + n > 250:
            raise Give("more than 250 registers")

        def f(r: int) -> int:
            return base + at[r] if r >= 1000 else r + n if r >= base else r
        for i in fn.code:
            i.rename(f)
        for h in fn.handlers:
            h[4] = f(int(h[4]))  # type: ignore[call-overload]
        fn.rtypes = {f(r): t for r, t in fn.rtypes.items()} | {base + at[v]: self.vtypes[v] for v in virtual if v in self.vtypes}
        fn.nregs = used + n
        self.count["field registers"] += n


# -- the image ----------------------------------------------------------------------------------------------

def read_functions(data: bytes) -> tuple[list[Fn], int, int]:
    r = il.Reader(data)
    r.raw(8)
    for _ in range(r.u32()):
        tag = r.u8()
        r.raw(8 if tag < 2 else r.u32())
    for _ in range(r.u32()):
        il.read_type(r)
    n = r.u32()
    start = r.at
    out = []
    for _ in range(n):
        at = r.at
        f = il.read_func(r)
        end = r.at
        q = il.Reader(data)
        q.at = at
        for _ in range(4):
            q.ztext()
        q.u32()
        q.u16()
        head = data[at:q.at]
        q.u16()
        lines_at = f.code_at + 4 * len(f.code)
        k = il.Reader(data)
        k.at = lines_at
        lines = [(k.u32(), k.u32()) for _ in range(k.u32())]
        # (from the register count to the size of the code: its parameters and types)
        size_at = f.code_at - 4
        while data[size_at:size_at + 4] != struct.pack("<I", len(f.code)) or any(data[size_at + 4:f.code_at]):
            size_at -= 1
        code, handlers = decode(f, lines)
        out.append(Fn(f, head, data[q.at:size_at], lines, code, f.nregs, handlers, dict(f.rtypes)))
        r.at = end
    return out, start, r.at


def write(data: bytes, fns: list[Fn], start: int, end: int) -> bytes:
    b = bytearray(data[:start])
    for fn in fns:
        code, lines, handlers = encode(fn)
        b += fn.head + struct.pack("<H", max(fn.nregs, fn.f.nparams, 1)) + fn.mid + struct.pack("<I", len(code))
        while len(b) & 3:
            b.append(0)
        b += struct.pack(f"<{len(code)}I", *code)
        b += struct.pack("<I", len(lines)) + b"".join(struct.pack("<II", *x) for x in lines)
        b += struct.pack("<I", len(handlers)) + b"".join(struct.pack("<IIIiHH", *x, 0) for x in handlers)
        b += struct.pack("<I", len(fn.rtypes)) + b"".join(struct.pack("<HHI", r, 0, t + 1) for r, t in sorted(fn.rtypes.items()))
    return bytes(b) + data[end:]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("image", type=Path)
    ap.add_argument("-o", "--out", type=Path, required=True)
    ap.add_argument("--no-inline", action="store_true")
    ap.add_argument("--no-objects", action="store_true")
    ap.add_argument("--no-clean", action="store_true", help="only functions that something was done to are cleaned")
    ap.add_argument("--same", action="store_true", help="read and write alone: the image must come out as it was")
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--limit", type=int, default=60)
    ap.add_argument("--stats", action="store_true")
    a = ap.parse_args()
    data = a.image.read_bytes()
    names = il.dyn_names()
    DYN_CALLS.update(names.index(n) for n in ("Call", "CallMethod"))
    fns, start, end = read_functions(data)
    if a.same:
        a.out.write_bytes(write(data, fns, start, end))
        return 0 if a.out.read_bytes() == data else 1
    im = il.read_image(data)
    s = Shrink(im, {f.f.name: f for f in fns}, a)
    sys.setrecursionlimit(10000)
    size = sum(len(f.f.code) for f in fns)
    for f in fns:
        s.optimise(f.f.name)
    a.out.write_bytes(write(data, fns, start, end))
    if a.stats:
        print(f"{a.image.stem}: code {size} -> {sum(len(encode(f)[0]) for f in fns)} words; " + ", ".join(f"{k} {v}" for k, v in sorted(s.count.items())))
    return 0


if __name__ == "__main__":
    sys.exit(main())
