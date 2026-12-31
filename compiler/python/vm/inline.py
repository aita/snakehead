# SPDX-License-Identifier: MIT
"""Small functions in the place of their calls, in the bytecode of a whole program, before its image is written
(compiler/ocaml/src/vm/inline.ml, docs/design/bytecode-opt.md, 7: which functions, why the recursion limit stays, and what
a line of an instruction taken in is; its places, for the table beside an image, are not ported). Each step is the OCaml's, in its order: the images are the same bytes."""

from __future__ import annotations

from dataclasses import dataclass, replace

from vm.vm_ops import (
    ABSF,
    ABSI,
    ADDF,
    ADDI,
    ANYIS,
    APPEND,
    BAND,
    BIND,
    BINDV,
    BOR,
    BOX,
    BXOR,
    CALL,
    CALLF,
    CALLM,
    CALLN,
    CALLV,
    CHECK,
    CMPIF,
    CONCAT,
    DDEL,
    DGET,
    DIN,
    DITEMS,
    DIVF,
    DIVI,
    DKEYS,
    DLEN,
    DSET,
    DVALUES,
    DYN,
    DYN2,
    DYNTO,
    ECHO,
    EQF,
    EQI,
    EQS,
    EQT,
    EXCSTR,
    F2I,
    FDIVF,
    FDIVI,
    FIX,
    FIXED,
    FORGT,
    FORLT,
    FUNC,
    GEF,
    GEI,
    GEN,
    GES,
    GETF,
    GETFC,
    GETG,
    GTF,
    GTI,
    GTS,
    HALT,
    I2F,
    INVI,
    IS,
    ISINST,
    JF,
    JFEQF,
    JFEQI,
    JFGEF,
    JFGEI,
    JFGTF,
    JFGTI,
    JFLEF,
    JFLEI,
    JFLTF,
    JFLTI,
    JFNEF,
    JFNEI,
    JMP,
    JOIN,
    JT,
    LAPPEND,
    LAPPENDB,
    LAPPENDF,
    LAPPENDI,
    LAPPENDR,
    LAPPENDV,
    LEF,
    LEI,
    LES,
    LFIND,
    LGET,
    LGETB,
    LGETF,
    LGETI,
    LGETR,
    LGETV,
    LIN,
    LLEN,
    LOADB,
    LOADI,
    LOADK,
    LOADNIL,
    LOOP,
    LSET,
    LSETB,
    LSETF,
    LSETI,
    LSETR,
    LSETV,
    LSLICE,
    LTF,
    LTI,
    LTS,
    MODF,
    MODI,
    MOV,
    MULF,
    MULI,
    NEF,
    NEGF,
    NEGI,
    NEI,
    NES,
    NEW,
    NEWDICT,
    NEWEXC,
    NEWLIST,
    NEWTUP,
    NOP,
    NOT,
    NOTNONE,
    ORD,
    PARSEF,
    PARSEI,
    POWF,
    POWI,
    PRINT,
    QDYN,
    RAISE,
    REPR,
    RERAISE,
    RESUME,
    RET,
    RET0,
    SETF,
    SETFS,
    SETG,
    SGET,
    SHARE,
    SHL,
    SHR,
    SIN,
    SLICE,
    STRLEN,
    STRMUL,
    SUBF,
    SUBI,
    TGET,
    TOSTR,
    TRUTH,
    UNBOX,
    YIELD,
)

LIMIT = 60  # the instructions of the largest function taken in


class Give(Exception):
    """What the pass leaves as it was."""


@dataclass(eq=False)
class Raw:
    """A function as the generator made it, and as its image has it."""

    name: str
    params: int
    count: int  # its registers
    def_line: int
    words: list[int]
    lines: list[tuple[int, int]]  # from a pc on, its line
    catches: list[tuple[int, int, int, int, int]]  # start, end, target, class, register
    types: list[tuple[int, int]]  # the typed registers, in order, and 1 + their types


@dataclass(frozen=True)
class Pos:
    """Where an instruction is of: a line, and, of one taken in, the function's reference and the call's place."""

    line: int
    callee: int
    up: int  # an index of Inliner.places; -1: not taken in


@dataclass(eq=False)
class Ins:
    op: int
    a: int
    b: int
    c: int
    bx: int
    words: list[int]  # (never changed in place: a copy of the instruction has the same)
    dest: Ins | None
    pos: int  # an index of Inliner.places
    k: int = 0  # its index, set by number()


@dataclass(eq=False)
class Catch:
    start: Ins
    end: Ins | None
    target: Ins
    cls: int
    reg: int


# Fn.state
READ = 0
UNDER_WAY = 1
DONE = 2
LEFT = 3  # as it was


@dataclass(eq=False)
class Fn:
    raw: Raw
    code: list[Ins]
    nregs: int
    handlers: list[Catch]
    state: int
    changed: bool = False


# -- what an instruction reads and writes (runtime/vm/opcodes.def) --

WIDE = {JFEQI, JFNEI, JFLTI, JFLEI, JFGTI, JFGEI, JFEQF, JFNEF, JFLTF, JFLEF, JFGTF, JFGEF, FORLT, FORGT}
ONE_WORD = {EQT, ORD, LFIND, CMPIF, CALL, CALLV, CALLM, CALLN, NOTNONE, FUNC, BIND, BINDV, RESUME, NEWLIST, LIN, DITEMS}
ONE_WORD |= {LGETV, LSETV, LAPPENDV, FIX}
ONE_WORD |= {NEWTUP, TOSTR, REPR, TRUTH, NEWEXC, ISINST, ECHO, BOX, ANYIS, DYN, DYN2, QDYN, DYNTO} | WIDE
SHORT = {JMP, JT, JF, LOOP}
WITH_BX = {LOADK, LOADI, GETG, SETG, NEW, JMP, JT, JF, LOOP}
CALLS = {CALL, CALLV, CALLM, CALLF}
ENDS = {RET, RET0, RAISE, RERAISE, JMP, LOOP, HALT}
READS_BC = {ADDI, SUBI, MULI, FDIVI, MODI, POWI, BAND, BOR, BXOR, SHL, SHR, ADDF, SUBF, MULF, DIVF, FDIVF, MODF, POWF, DIVI}
READS_BC |= {EQI, NEI, LTI, LEI, GTI, GEI, EQF, NEF, LTF, LEF, GTF, GEF, EQS, NES, LTS, LES, GTS, GES, CMPIF, EQT, IS, FIX}
READS_BC |= {LGET, LGETI, LGETF, LGETB, LGETR, LGETV, LIN, DGET, DIN, SGET, CONCAT, STRMUL, SIN, ORD, LFIND, DYN2}
READS_B = {MOV, NEGI, INVI, NEGF, I2F, NOT, GETF, LLEN, DLEN, DKEYS, DVALUES, DITEMS, TGET, STRLEN, REPR, FIXED, TRUTH}
READS_B |= {EXCSTR, F2I, PARSEI, PARSEF, ABSI, ABSF, ISINST, BIND, BINDV, BOX, ANYIS, UNBOX, DYNTO, GETFC, TOSTR}
READS_NONE = {LOADK, LOADI, LOADNIL, LOADB, GETG, NEW, NEWDICT}
READS_AB = {LAPPEND, LAPPENDI, LAPPENDF, LAPPENDB, LAPPENDR, LAPPENDV, DDEL, CHECK}
READS_ABC = {LSET, LSETI, LSETF, LSETB, LSETR, LSETV, DSET}
READS_A = {JT, JF, SETG, RET, RAISE, RERAISE, NOTNONE}
NOTHING = {NOP, JMP, LOOP, RET0, HALT}
FROM_B = {DYN, NEWLIST, NEWTUP, JOIN, FUNC}
SLICES = {SLICE, LSLICE}
FORS = {FORLT, FORGT}
SETS = {SETF, SETFS}
# (no effect but the result, and nothing raised)
PURE = {MOV, LOADK, LOADI, LOADNIL, LOADB, GETG, NEW, GETF, ADDI, SUBI, MULI, BAND, BOR, BXOR, NEGI, INVI, ABSI, ADDF, SUBF}
PURE |= {MULF, NEGF, ABSF, EQI, NEI, LTI, LEI, GTI, GEI, EQF, NEF, LTF, LEF, GTF, GEF, CMPIF, NOT, IS, TGET, LLEN, STRLEN}
PURE |= {NEWTUP, ISINST, EQS, NES, LTS, LES, GTS, GES, FIX}
DEFINES = READS_BC | READS_B | READS_NONE | CALLS | FORS | FROM_B | SLICES | {CALLN, NEWEXC}
# a read that only looks at a str's text (and CALLN of a native that does: LOOKS_NATIVES)
LOOKS = {CONCAT, EQS, NES, LTS, LES, GTS, GES, SIN, STRLEN, SGET, STRMUL, SLICE, TRUTH, PARSEI, PARSEF, JOIN, PRINT}
LOOKS_NATIVES = ["str.count", "str.endswith", "str.find", "str.index", "str.is", "str.rfind", "str.rindex", "str.startswith"]
# (what no function taken in has)
NEVER = {GEN, YIELD, RESUME, HALT, RERAISE, PRINT, ECHO}
# (what may run the program's code, by a method of an Any's class, or a host's)
MAYBE = {DYN, DYN2, EQT, ORD, LIN, LFIND, REPR, EXCSTR, CALLN}

CALM = ["math.", "str.", "int.", "float.", "random.", "b.", "arr.", "time."]
CALM_NAMES = {"exc.setargs", "dict.get", "dict.len", "list.pop", "chr", "ord", "round", "divmod_f"}
CALM_NAMES |= {"max2_i", "min2_i", "max2_f", "min2_f"}


def words_after(op: int) -> int:
    return 2 if op == UNBOX else 1 if op in ONE_WORD else 0


def windowed(op: int) -> bool:
    """Whether its registers are one run."""
    return op in CALLS or op == CALLN or op == PRINT or op in FROM_B or op in SLICES


def run_of(i: Ins) -> list[int]:
    """The registers read as one run."""
    o = i.op
    if o == CALLF:
        first, n = i.a, i.b + 1
    elif o == CALL or o == CALLV or o == CALLM or o == CALLN:
        first, n = i.a, i.b
    elif o == PRINT:
        first, n = i.a, i.b + (2 if i.c & 2 != 0 else 0)
    elif o in FROM_B:
        first, n = i.b, i.c
    elif o in SLICES:
        first, n = i.c, 2
    else:
        raise Give(f"no rule for {o}")
    return list(range(first, first + n))


def uses(i: Ins) -> list[int]:
    o = i.op
    if o in READS_BC:
        return [i.b, i.c]
    if o in READS_B:
        return [i.b]
    if o in READS_NONE or o in NOTHING:
        return []
    if o in READS_A:
        return [i.a]
    if o in FORS or o in READS_ABC:
        return [i.a, i.b, i.c]
    if o in WIDE or o in READS_AB:
        return [i.a, i.b]
    if o in SETS:
        return [i.a, i.c]
    if o == NEWEXC:
        return [i.b] if i.c != 0 else []
    out = run_of(i)
    if o in SLICES:
        out.append(i.b)
    return out


def defines(i: Ins) -> int:
    return i.a if i.op in DEFINES else -1


def signed(w: int) -> int:
    w &= 0xFFFFFFFF
    return w - 0x100000000 if w & 0x80000000 != 0 else w


# -- the code of a function --


def number(fn: Fn) -> None:
    for k, i in enumerate(fn.code):
        i.k = k


def drop(fn: Fn, keep: list[bool]) -> None:
    """Instructions go; what jumped to one goes to the next that stays."""
    number(fn)
    n = len(fn.code)
    following: list[Ins | None] = [None] * (n + 1)
    for k in range(n - 1, -1, -1):
        following[k] = fn.code[k] if keep[k] else following[k + 1]
    for k, i in enumerate(fn.code):
        d = i.dest
        if keep[k] and d is not None:
            t = following[d.k]
            if t is None:
                raise Give("a jump past the end")
            i.dest = t
    handlers: list[Catch] = []
    for h in fn.handlers:
        start = following[h.start.k]
        end = None if h.end is None else following[h.end.k]
        target = following[h.target.k]
        if start is not None and target is not None and end is not start:
            handlers.append(Catch(start, end, target, h.cls, h.reg))
    fn.handlers = handlers
    fn.code = [i for k, i in enumerate(fn.code) if keep[k]]


def covers(h: Catch, k: int) -> bool:
    return h.start.k <= k and (h.end is None or k < h.end.k)


def make_nop(i: Ins) -> None:
    i.op = NOP
    i.a = 0
    i.b = 0
    i.c = 0
    i.bx = 0
    i.words = []
    i.dest = None


def reach(fn: Fn) -> None:
    """What nothing reaches goes."""
    number(fn)
    n = len(fn.code)
    seen = [False] * n
    work = [0]
    while len(work) > 0:
        k = work.pop()
        while k < n and not seen[k]:
            seen[k] = True
            i = fn.code[k]
            for h in fn.handlers:
                if covers(h, k):
                    work.append(h.target.k)
            d = i.dest
            if d is not None:
                work.append(d.k)
            k = n if i.op in ENDS else k + 1
    for h in fn.handlers:  # (a handler's bounds stay)
        for bound in [h.start, h.end, h.target]:
            if bound is not None and not seen[bound.k]:
                seen[bound.k] = True
                make_nop(bound)
    if not all(seen):
        drop(fn, seen)


@dataclass(eq=False)
class Block:
    start: int
    end: int
    succ: list[int]
    throws: list[tuple[int, int]]  # the handlers that cover it: each one's block and register
    live_in: set[int]


class Inliner:
    """One program's: what of its tables the pass asks."""

    def __init__(self, funcrefs: list[str], natives: list[str], plain_types: set[int], dyn_calls: set[int]) -> None:
        self.refs = funcrefs
        self.calm = [n in CALM_NAMES or any(n.startswith(p) for p in CALM) for n in natives]
        self.plain_types = plain_types  # those whose str() and == run nothing of the program's
        self.dyn_calls = dyn_calls  # the operations of DYN that call: a frame lies over the window
        self.looking = [any(n.startswith(p) for p in LOOKS_NATIVES) for n in natives]
        self.print_reads = True
        self.places: list[Pos] = []
        self.known: dict[Pos, int] = {}  # each place's index
        self.by_name: dict[str, Fn] = {}

    def place(self, line: int, callee: int, up: int) -> int:
        p = Pos(line, callee, up)
        i = self.known.get(p)
        if i is not None:
            return i
        n = len(self.places)
        self.known[p] = n
        self.places.append(p)
        return n

    def under(self, callee: int, up: int, at: int) -> int:
        """A place in a function taken in at `up`."""
        p = self.places[at]
        if p.up < 0:
            return self.place(p.line, callee, up)
        return self.place(p.line, p.callee, self.under(callee, up, p.up))

    def clobbers(self, i: Ins) -> int:
        """The first of the registers that a frame lies over; -1: none."""
        if i.op in CALLS:
            return i.a
        return i.b if i.op == DYN and i.words[0] & 255 in self.dyn_calls else -1

    def quiet(self, i: Ins) -> bool:
        """An instruction of MAYBE that runs nothing of the program's or a host's."""
        w = i.words[0] if len(i.words) > 0 else 0
        if i.op == CALLN:
            return self.calm[w]
        return i.op in {EQT, ORD, LIN, LFIND} and w & 0x3FFFFFFF in self.plain_types

    def read(self, r: Raw) -> Fn:
        n = len(r.words)
        at: list[Ins | None] = [None] * (n + 1)
        code: list[Ins] = []
        jumps: list[tuple[Ins, int]] = []
        pc = 0
        line = 0
        pos = self.place(r.def_line, -1, -1)
        while pc < n:
            while line < len(r.lines) and r.lines[line][0] <= pc:
                pos = self.place(r.lines[line][1], -1, -1)
                line += 1
            w = r.words[pc]
            op = w & 255
            m = words_after(op)
            i = Ins(op, w >> 8 & 255, w >> 16 & 255, w >> 24 & 255, 0, r.words[pc + 1 : pc + 1 + m], None, pos)
            if op in WITH_BX:
                i.b = 0
                i.c = 0
                i.bx = w >> 16 & 0xFFFF
            at[pc] = i
            code.append(i)
            pc += 1 + m
            if op in SHORT:
                jumps.append((i, pc + i.bx - 32768))
            elif op in WIDE:
                jumps.append((i, pc + signed(i.words[0])))
        for i, t in jumps:
            i.dest = there(at, t)
        handlers = [Catch(there(at, s), None if e >= n else there(at, e), there(at, t), c, reg) for s, e, t, c, reg in r.catches]
        return Fn(r, code, r.count, handlers, READ)

    def write(self, fn: Fn) -> Raw:
        """Lines: (from a pc on, its line). Of an instruction taken in, bit 31 and the place in this very table of what it
        is of: two entries at its end, (bit 31 and the function's reference, the line in it), (all bits, the call's own value: a
        line, or such a place before this one)."""
        n = 0
        for i in fn.code:
            i.k = n
            n += 1 + len(i.words)
        words: list[int] = []
        lines: list[tuple[int, int]] = []
        last = -1
        for i in fn.code:
            if i.pos != last:
                last = i.pos
                lines.append((i.k, last))
            after = i.k + 1 + len(i.words)
            d = i.dest
            if d is not None:
                if i.op in SHORT:
                    i.bx = d.k - after + 32768
                    if i.bx < 0 or i.bx > 65535:
                        raise Give("a long jump")
                else:
                    i.words = [d.k - after & 0xFFFFFFFF]
            if i.a > 255 or i.b > 255 or i.c > 255:
                raise Give("registers")
            words.append(i.op | i.a << 8 | (i.bx << 16 if i.op in WITH_BX else i.b << 16 | i.c << 24))
            words.extend(i.words)
        marks: dict[int, int] = {}
        more: list[tuple[int, int]] = []
        own = [(pc, self.line_value(p, len(lines), marks, more)) for pc, p in lines]
        catches = [(h.start.k, n if h.end is None else h.end.k, h.target.k, h.cls, h.reg) for h in fn.handlers]
        r = fn.raw
        return Raw(r.name, r.params, max(fn.nregs, r.params, 1), r.def_line, words, own + more, catches, r.types)

    def line_value(self, at: int, nlines: int, marks: dict[int, int], more: list[tuple[int, int]]) -> int:
        p = self.places[at]
        if p.up < 0:
            return p.line
        known = marks.get(at)
        if known is not None:
            return known
        up = self.line_value(p.up, nlines, marks, more)
        v = 0x80000000 | nlines + len(more)
        more.append((0x80000000 | p.callee, p.line))
        more.append((0xFFFFFFFF, up))
        marks[at] = v
        return v

    # -- the flow of a function --

    def back(self, fn: Fn, blocks: list[Block], b: Block, i: Ins, live: set[int]) -> None:
        """What is live before an instruction, from what is after it."""
        live.discard(defines(i))
        over = self.clobbers(i)
        if over >= 0:
            live -= set(range(over, 256))
        for r in uses(i):
            if r > 255:
                raise Give("registers")
            live.add(r)
        if i.op == TOSTR and self.print_reads:  # (a print()'s other arguments are read where it raises)
            live |= set(range(min(256, fn.nregs)))
        thrown(blocks, b, live)

    def flow(self, fn: Fn) -> list[Block]:
        number(fn)
        n = len(fn.code)
        lead = [False] * (n + 1)
        lead[0] = True
        for i in fn.code:
            d = i.dest
            if d is not None:
                lead[d.k] = True
                lead[i.k + 1] = True
            if i.op in ENDS:
                lead[i.k + 1] = True
        for h in fn.handlers:
            lead[h.start.k] = True
            lead[h.target.k] = True
            if h.end is not None:
                lead[h.end.k] = True
        starts = [k for k in range(n) if lead[k]]
        block = {k: b for b, k in enumerate(starts)}
        blocks: list[Block] = []
        for b, k in enumerate(starts):
            end = starts[b + 1] if b + 1 < len(starts) else n
            last = fn.code[end - 1]
            succ: list[int] = []
            if last.dest is not None:
                succ.append(block[last.dest.k])
            if last.op not in ENDS and end < n:
                succ.append(b + 1)
            throws = [(block[h.target.k], h.reg) for h in fn.handlers if covers(h, k)]
            nothing: set[int] = set()
            blocks.append(Block(k, end, succ, throws, nothing))
        changed = True
        while changed:
            changed = False
            for one in reversed(blocks):
                live = at_end(blocks, one)
                for k in range(one.end - 1, one.start - 1, -1):
                    self.back(fn, blocks, one, fn.code[k], live)
                if live != one.live_in:
                    one.live_in = live
                    changed = True
        return blocks

    # -- moves passed on, results written where they are wanted, dead instructions dropped --

    def clean(self, fn: Fn) -> None:
        for _ in range(8):
            was = [(i.op, i.a, i.b, i.c) for i in fn.code]
            reach(fn)
            self.pass_moves(fn)
            self.drop_dead(fn)
            if was == [(i.op, i.a, i.b, i.c) for i in fn.code]:
                return

    def pass_moves(self, fn: Fn) -> None:
        for b in self.flow(fn):
            copy: dict[int, int] = {}
            for k in range(b.start, b.end):
                i = fn.code[k]
                if len(copy) > 0:
                    if i.op in SLICES:
                        i.b = copy.get(i.b, i.b)
                    elif not windowed(i.op):
                        rename_read(i, copy)
                    d = defines(i)
                    over = i.a if i.op == CALLN else self.clobbers(i)
                    for x, y in list(copy.items()):
                        if x == d or y == d or (over >= 0 and (x >= over or y >= over)):
                            del copy[x]
                if i.op == MOV and i.a != i.b:
                    copy[i.a] = i.b

    def drop_dead(self, fn: Fn) -> None:
        blocks = self.flow(fn)
        n = len(fn.code)
        keep = [True] * n
        dead_after = [False] * n  # (of a MOV's source)
        for b in blocks:
            live = at_end(blocks, b)
            for k in range(b.end - 1, b.start - 1, -1):
                i = fn.code[k]
                if i.op in PURE and defines(i) not in live:
                    keep[k] = False
                elif i.op == NOP or (i.op == MOV and i.a == i.b):
                    keep[k] = False
                elif i.op == JMP and k + 1 < n and i.dest is fn.code[k + 1]:
                    keep[k] = False
                else:
                    if i.op == MOV:
                        dead_after[k] = i.b not in live
                    self.back(fn, blocks, b, i, live)
            last: dict[int, int] = {}  # by register: what wrote it, with nothing read or written of it since
            for k in range(b.start, b.end):
                if not keep[k]:
                    continue
                i = fn.code[k]
                j = last.get(i.b, -1) if i.op == MOV and dead_after[k] and len(b.throws) == 0 else -1
                if j >= 0 and self.may_write(fn, keep, j, k, i.a):
                    fn.code[j].a = i.a
                    keep[k] = False
                    last.pop(i.b, -1)
                    last[i.a] = j
                    continue
                for r in uses(i):
                    last.pop(r, -1)
                if self.clobbers(i) >= 0:
                    last.clear()
                d = defines(i)
                if d >= 0:
                    last[d] = k
        if not all(keep):
            drop(fn, keep)

    def may_write(self, fn: Fn, keep: list[bool], j: int, k: int, r: int) -> bool:
        """Whether instruction j can write register r itself, in the place of the move at k."""
        if windowed(fn.code[j].op) or fn.code[j].op in WIDE:
            return False
        for m in range(j + 1, k):
            if keep[m]:
                y = fn.code[m]
                if defines(y) == r or self.clobbers(y) >= 0 or y.op == CALLN or r in uses(y):
                    return False
        return True

    # -- calls taken in --

    def fits(self, fn: Fn) -> bool:
        if len(fn.code) > LIMIT or len(fn.handlers) > 0:
            return False
        number(fn)
        for i in fn.code:
            if i.op in NEVER:
                return False
            if i.op == TOSTR:
                if i.words[0] not in self.plain_types:
                    return False
            elif i.op in MAYBE:
                if not self.quiet(i):
                    return False
            elif self.clobbers(i) >= 0:
                return False
            if i.dest is not None and i.dest.k <= i.k:
                return False
        return True

    def arguments(self, g: Fn, base: int, before: list[Ins]) -> dict[int, int]:
        """What a function's parameters are in the place of a call whose window is at `base`, from the code before it: the
        register of the caller's that the argument was copied from, where neither is written since and the function does
        not write the parameter. So the copy goes, if nothing needs it in the window, and the JIT knows the type of what
        is worked on."""
        found: dict[int, int] = {}
        wanted = set(range(g.raw.params))
        for i in g.code:
            wanted.discard(defines(i))
            over = self.clobbers(i)
            if over >= 0:
                wanted -= set(range(over, 256))
        written: set[int] = set()
        above = 512  # all from here on are written too
        for back in range(100):
            k = len(before) - 1 - back
            if k < 0 or len(wanted) == 0 or before[k].op in ENDS:
                break
            m = before[k]
            d = defines(m)
            if d >= base and d - base in wanted:
                wanted.discard(d - base)
                if m.op == MOV and m.b < base and m.b not in written and m.b < above:
                    found[d - base] = m.b
            if d >= 0:
                written.add(d)
            over = self.clobbers(m)
            if over >= 0:
                above = min(above, over)
                wanted -= set(range(max(0, over - base), 256))
            if m.k == TARGET:
                break
        return found

    def optimise(self, fn: Fn) -> None:
        if fn.state != READ:
            return
        fn.state = UNDER_WAY
        if any(i.op == GEN or i.op == YIELD or i.op == RESUME for i in fn.code):
            fn.state = LEFT
            return
        for i in fn.code:
            if i.dest is not None:
                i.dest.k = TARGET
        for h in fn.handlers:
            h.target.k = TARGET
        out: list[Ins] = []
        for i in fn.code:
            out.append(i)
            if i.op != CALL:
                continue
            g = self.by_name.get(self.refs[i.words[0]])
            if g is None:
                continue
            self.optimise(g)
            top = i.a + g.nregs
            if g.state != DONE or i.b != g.raw.params or top > 250 or len(out) >= 3000 or not self.fits(g):
                continue
            if any(i.a <= r < top for r, _ in fn.raw.types):
                continue
            fn.changed = True
            self.take_in(fn, g, i, out)
            fn.nregs = max(fn.nregs, top)
        if fn.changed:
            fn.code = out
            self.clean(fn)
            fn.nregs = nregs_of(fn)
        fn.state = DONE

    def take_in(self, fn: Fn, g: Fn, call: Ins, out: list[Ins]) -> None:
        """The code of g after its call, the last of `out`, which becomes nothing."""
        entry = self.flow(g)[0].live_in
        base = call.a
        here = call.pos
        ref = call.words[0]
        # (none where ways meet right before the call)
        found: dict[int, int] = {} if call.k == TARGET else self.arguments(g, base, out[:-1])
        make_nop(call)
        for r in sorted(entry):
            if r >= g.raw.params:
                out.append(Ins(LOADNIL, base + r, 0, 0, 0, [], None, here))
        copies = [replace(x, k=0) for x in g.code]
        stop = Ins(NOP, 0, 0, 0, 0, [], None, here, TARGET)
        for x, y in zip(g.code, copies):
            if x.dest is not None:
                copies[x.dest.k].k = TARGET
                y.dest = copies[x.dest.k]
            y.pos = self.under(ref, here, y.pos)
            if y.op == RET:
                y.op = MOV
                y.b = found.get(y.a, y.a + base)
            elif y.op == RET0:
                y.op = LOADNIL
                y.b = 0
            else:
                rename_moved(y, {} if windowed(y.op) else found, base)
                out.append(y)
                continue
            y.a = base
            y.c = 0
            out.append(y)
            out.append(Ins(JMP, 0, 0, 0, 0, [], stop, here))
        out.append(stop)

    # -- strs that grow (inline.ml, "strs that grow": what APPEND and SHARE do, and when) --

    def looks(self, i: Ins) -> bool:
        return i.op in LOOKS or (i.op == CALLN and self.looking[i.words[0]])

    def over(self, i: Ins) -> int:
        """The first of the registers that a call may write; 256: none."""
        r = i.a if i.op == CALLN else self.clobbers(i)
        return r if r >= 0 else 256

    def live_after(self, fn: Fn, blocks: list[Block], b: Block, k: int, r: int) -> bool:
        live = at_end(blocks, b)
        for m in range(b.end - 1, k, -1):
            self.back(fn, blocks, b, fn.code[m], live)
        return r in live

    def chain(self, fn: Fn, blocks: list[Block], b: Block, k: int) -> list[int]:
        """The CONCATs that together add to a register, the one that writes it last; none where it is not so."""
        r = fn.code[k].a
        found = [k]
        i = fn.code[k]
        j = k
        while i.b != r:
            t = i.b
            if i.c == r or i.c == t or self.live_after(fn, blocks, b, j, t):
                return []
            j -= 1
            while j >= b.start and defines(fn.code[j]) != t:
                i = fn.code[j]
                read = uses(i)
                if t in read or r in read or defines(i) == r or t >= self.over(i):
                    return []
                j -= 1
            if j < b.start or fn.code[j].op != CONCAT:
                return []
            i = fn.code[j]
            found.append(j)
        if len(found) > 1 and any(r in blocks[t].live_in for t, _ in b.throws):
            # (r is longer before what follows is evaluated: nothing may see that where it raises)
            for m in range(j, k):
                i = fn.code[m]
                if m not in found and i.op not in PURE and not (i.op == TOSTR and i.words[0] in self.plain_types):
                    return []
        return found

    def lent(self, fn: Fn, blocks: list[Block], b: Block, k: int, r: int, into: dict[int, int]) -> bool:
        """Whether the instruction at k only looks at register r, or copies it for a window of one that does."""
        i = fn.code[k]
        if self.looks(i):
            return True
        if i.op != MOV or i.a == r:
            return False
        w = i.a
        for m in range(k + 1, b.end):
            y = fn.code[m]
            if w in uses(y):
                return self.looks(y) and (defines(y) == w or not self.live_after(fn, blocks, b, m, w))
            if defines(y) == w or defines(y) == r or into.get(m, -1) == r or w >= self.over(y):
                return False
        return False

    def grow(self, fn: Fn) -> bool:
        typed = [r for r, _ in fn.raw.types]
        number(fn)
        loops = [(i.dest.k, i.k) for i in fn.code if i.dest is not None and i.dest.k <= i.k]
        adds = [i.k for i in fn.code if i.op == CONCAT and i.a in typed]
        looped = {k for k in adds if any(start <= k <= end for start, end in loops)}
        if len(looped) == 0:
            return False
        blocks = self.flow(fn)
        chains: list[tuple[int, list[int]]] = []
        in_loop: set[int] = set()
        at = 0
        for k in adds:
            while blocks[at].end <= k:
                at += 1
            ks = self.chain(fn, blocks, blocks[at], k)
            if len(ks) > 0:
                chains.append((fn.code[k].a, ks))
                if k in looped:
                    in_loop.add(fn.code[k].a)
        grown = sorted(in_loop)
        # the rooms' registers come after the locals': what lies above is the frames' that are called
        first = max([fn.raw.params] + [r + 1 for r in typed])
        if len(grown) == 0 or fn.nregs + len(grown) > 250 or any(h.reg in in_loop for h in fn.handlers):
            return False
        for i in fn.code:
            if self.over(i) < first or (i.dest is not None and defines(i) in in_loop):
                return False
            if windowed(i.op):
                run = run_of(i)
                if len(run) > 0 and run[0] < first <= run[-1]:
                    return False
        into: dict[int, int] = {}
        for r, ks in chains:
            if r in in_loop:
                for k in ks:
                    into[k] = r
        shares: list[list[int]] = []
        for b in blocks:
            for k in range(b.start, b.end):
                read = [] if k in into else uses(fn.code[k])
                shares.append([r for r in grown if r in read and not self.lent(fn, blocks, b, k, r, into)])
        room = {r: first + n for n, r in enumerate(grown)}
        moved = {r: r + len(grown) for r in range(first, 256)}
        out = [Ins(LOADI, room[r], 0, 0, 32768, [], None, fn.code[0].pos) for r in grown]
        for k, i in enumerate(fn.code):
            rename_moved(i, moved, 0)
            if k in into:
                i.op = APPEND
                i.a = into[k]
                i.b = i.c
                i.c = room[i.a]
                out.append(i)
                continue
            d = defines(i)
            if len(shares[k]) > 0:  # (what jumped to i goes to the first SHARE)
                own = replace(i, k=0)
                make_nop(i)
                i.op = SHARE
                i.a = shares[k][0]
                i.b = room[i.a]
                out.append(i)
                for r in shares[k][1:]:
                    out.append(Ins(SHARE, r, room[r], 0, 0, [], None, i.pos))
                out.append(own)
            else:
                out.append(i)
            if d in room:
                out.append(Ins(LOADI, room[d], 0, 0, 32768, [], None, i.pos))
        fn.code = out
        for h in fn.handlers:
            h.reg = moved.get(h.reg, h.reg)
        fn.nregs += len(grown)
        return True

    def finish(self, r: Raw, one: Fn | None) -> Raw:
        try:
            fn = one if one is not None and one.state == DONE and one.changed else self.read(r)
            self.print_reads = False
            try:
                grew = self.grow(fn)
            except Give:
                grew = False
            self.print_reads = True
            return self.write(fn) if grew or fn.changed else r
        except Give:
            return r

    def run(self, funcs: list[Raw], calls: bool) -> list[Raw]:
        """The program's functions with small ones in the place of their calls (where `calls`), and the strs that grow in
        place. (The last first, as the OCaml has them.)"""
        fns: list[Fn | None] = []
        for r in reversed(funcs):
            try:
                fn = self.read(r)
                self.by_name[r.name] = fn
                fns.append(fn)
            except Give:
                fns.append(None)
        for one in fns:
            if one is not None and calls:
                try:
                    self.optimise(one)
                except Give:
                    one.state = LEFT
        return [self.finish(r, one) for r, one in zip(funcs, reversed(fns))]


TARGET = -1  # (Ins.k of what something jumps to)


def there(at: list[Ins | None], pc: int) -> Ins:
    i = at[pc]
    if i is None:
        raise Give("a jump into an instruction")
    return i


def thrown(blocks: list[Block], b: Block, live: set[int]) -> None:
    for t, reg in b.throws:
        live |= blocks[t].live_in - {reg}


def at_end(blocks: list[Block], b: Block) -> set[int]:
    live: set[int] = set()
    for t in b.succ:
        live |= blocks[t].live_in
    thrown(blocks, b, live)
    return live


def rename_read(i: Ins, copy: dict[int, int]) -> None:
    """Each register that is read, but the one written too, becomes the one it is a copy of. (Not a window's)"""
    o = i.op
    if o in READS_BC or o in FORS or o in READS_ABC:
        i.b = copy.get(i.b, i.b)
        i.c = copy.get(i.c, i.c)
    elif o in READS_B or o in WIDE or o in READS_AB or (o == NEWEXC and i.c != 0):
        i.b = copy.get(i.b, i.b)
    elif o in SETS:
        i.c = copy.get(i.c, i.c)
    if o not in NOTHING and o not in DEFINES:
        i.a = copy.get(i.a, i.a)


def rename_moved(i: Ins, found: dict[int, int], base: int) -> None:
    """The registers of an instruction taken in: a parameter's, where it is known to be one of the caller's (`found`; none for
    a window), else the one in the window at `base`."""
    o = i.op
    if o in READS_BC or o in FORS or o in READS_ABC or o in SLICES:
        i.b = found.get(i.b, i.b + base)
        i.c = found.get(i.c, i.c + base)
    elif o in READS_B or o in WIDE or o in READS_AB or o in FROM_B or (o == NEWEXC and i.c != 0):
        i.b = found.get(i.b, i.b + base)
    elif o in SETS:
        i.c = found.get(i.c, i.c + base)
    if o not in NOTHING:
        i.a = found.get(i.a, i.a + base)


def nregs_of(fn: Fn) -> int:
    top = fn.raw.params
    for i in fn.code:
        for r in uses(i):
            top = max(top, r + 1)
        top = max(top, defines(i) + 1)
    for h in fn.handlers:
        top = max(top, h.reg + 1)
    for r, _ in fn.raw.types:
        top = max(top, r + 1)
    return top
