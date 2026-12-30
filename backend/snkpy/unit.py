# SPDX-License-Identifier: MIT
"""A loop of the VM's bytecode as a unit that the VM enters at the loop's head: `fn(registers) -> pc`.

It is the guarded form of `front.py` for the instructions of one loop, and differs in how it begins and ends:

- **it begins** with what the VM's registers hold there. An `Any` is taken to be of the type it has at that moment, and tested;
- **it ends** by writing back the registers that it changed, and gives the pc from which the interpreter goes on: where a test fails, where the
  loop is left, at an instruction that is not taken (ALLOWED), and at a loop's head where the VM wants a safe point.

**It calls nothing and makes no object**, so it needs no word with the collector: a reference is only read, or moved from register to
register. An int that goes to a register of `Any`s is tested to have 48 bits, since a larger one would have to be an object.
"""

from __future__ import annotations

from snkbe.flat import Flat
from snkbe.layout import MirError
from snkbe.ranges import find_ranges
from snkbe.shape import T_I8, T_I64, T_PTR
from snkbe.table import core_table
from snkbe.tidy import reduce_params, tidy
from snkpy import image as im
from snkpy.flow import Flow
from snkpy.front import D_EQ, D_GE, D_LEN, VERSIONS, Front, Refused
from snkpy.image import Func, read_image
from snkpy.kinds import *
from snkpy.opcodes import *
from snkpy.ops import extend
from snkx64.alloc import Refused as NoCode
from snkx64.emit import compile_flat

ALLOWED = [False] * 256
for number in [NOP, MOV, LOADK, LOADI, LOADB, ADDI, SUBI, MULI, FDIVI, MODI, BAND, BOR, BXOR, NEGI, INVI, ADDF, SUBF, MULF, DIVF, NEGF]:
    ALLOWED[number] = True
for number in [I2F, NOT, JMP, JT, JF, LOOP, FORLT, FORGT, BOX, UNBOX, ANYIS, DYN, DYN2, CMPIF, ABSF, LLEN, LGETI, LGETF, LGETB, LGETR, LOADNIL, IS, GETF, NOTNONE]:
    ALLOWED[number] = True
for number in [LSETF, LSETB, *range(EQI, GEF + 1), *range(JFEQI, JFGEF + 1)]:
    ALLOWED[number] = True

# the VM's variables that the code reads and writes, in the order in which the VM gives their addresses
PLACES = ["vm.interrupt", "vm.to_step", "vm.fails", "vm.count"]
INTERRUPT, TO_STEP, FAILS, COUNT = range(4)
MOST = 62  # registers: a set of them is one int, which may have 64 bits only
FEW = 8  # so often a unit is begun again without an instruction that turned out not to be taken


class Way:
    """A way out of the unit."""

    def __init__(self, pc: int, block: int, env: list[int], kinds: list[int], counts: bool) -> None:
        self.pc = pc
        self.block = block
        self.env = env
        self.kinds = kinds
        self.counts = counts  # a guard that failed, or an instruction that is not taken


class Unit(Front):
    def __init__(self, kinds: Kinds, func: Func, head: int, known: list[list[int]], held: list[int], fail: int, every: int, fields: int) -> None:
        """`known`: the types of the registers before each instruction; `held`: what the registers hold now, a word each. A test: guard
        `fail` (-2: each) fails every so many times, a power of two. `fields`: where an object's fields start; 0: that depends."""
        super().__init__(kinds, func, True, head, False)
        self.known = self.plain = known
        self.now = held
        self.fail = fail
        self.every = every
        self.body: list[bool] = []  # by pc: a block of the loop begins there
        self.stop: list[bool] = [False] * len(func.code)  # not taken: the unit is left before it
        self.touched = 0  # the registers that the loop reads or writes
        self.loaded = [-1] * func.nregs  # what they held at first
        self.twins: dict[int, list[tuple[int, int]]] = {}  # by pc: registers that nothing reads, and one that holds the same
        self.out: list[Way] = []
        self.failed: Way | None = None  # of the instruction at hand
        self.file = -1  # the VM's registers
        self.lose = False
        self.int = K_SMALL
        self.header = fields

    # ---- which blocks

    def find_twins(self) -> None:
        """Today's JIT goes on behind the way out with a value that it keeps in the processor's registers, and takes it from any of the VM's
        registers that a MOV gave it: one that nothing reads later too. So such a one has to be written."""
        n = len(self.f.code)
        led = [False] * (n + 1)
        for pc in range(n):
            if self.at[pc] >= 0 and self.jump(pc) >= 0:
                led[self.jump(pc)] = True
        groups: list[list[int]] = []  # of registers that hold the same, by a MOV since the last place a jump leads to
        pc = 0
        while pc < n:
            if led[pc]:
                groups = []
            live = self.live[pc]
            for g in groups:
                q = -1
                for r in g:
                    if live >> r & 1:
                        q = r
                if q >= 0:
                    for r in g:
                        if not live >> r & 1:
                            if pc not in self.twins:
                                self.twins[pc] = []
                            self.twins[pc].append((r, q))
            w = self.writes(pc)
            if w >= 0:
                op, a, b, _ = self.parts(pc)
                if op != MOV or a != b:
                    groups = [[r for r in g if r != w] for g in groups]
                if op == MOV and a != b:
                    of = [g for g in groups if b in g]
                    if of:
                        of[0].append(a)
                    else:
                        groups.append([b, a])
            pc = self.at[pc]

    def find_loop(self) -> None:
        """The blocks that lead back to the head without passing it."""
        n = len(self.f.code)
        ways: dict[int, list[int]] = {s: [] for s in self.starts}
        for s in self.starts:
            for to in self.ends(self.block(s)[-1]):
                ways[to].append(s)
        inside = self.reached()
        self.body = [False] * (n + 1)
        self.body[self.entry] = True
        todo = [s for s in ways[self.entry] if inside[s]]
        while todo:
            s = todo.pop()
            if not self.body[s]:
                self.body[s] = True
                todo += [p for p in ways[s] if inside[p]]
        for s in self.starts:
            if self.body[s]:
                for pc in self.block(s):
                    self.touched |= self.masks[pc]
                    w = self.writes(pc)
                    if w >= 0:
                        self.touched |= 1 << w

    def reached(self) -> list[bool]:
        """What is reached from the head."""
        out = [False] * (len(self.f.code) + 1)
        todo = [self.entry]
        out[self.entry] = True
        while todo:
            for to in self.ends(self.block(todo.pop())[-1]):
                if not out[to]:
                    out[to] = True
                    todo.append(to)
        return out

    def kind_now(self, r: int) -> int:
        """What register r is taken to hold at the head."""
        if not self.touched >> r & 1 or not self.live[self.entry] >> r & 1:
            return UNSET
        t = self.known[self.entry][r]
        if t == K_ANY:
            w = self.now[r]
            return K_SMALL if w >> 48 & 0xFFFF == 0xFFFF else K_FLOAT if w < 0 or w >= 1 << 49 else K_ANY
        if t == K_INT:
            return K_SMALL
        if t == UNSET or t == K_CLASH or t == K_NONE or self.k.mir[t] < 0:
            return K_OBJECT  # (a word; whoever reads it as something is refused)
        return t

    def step(self, pc: int) -> None:
        op, a, b, c = self.parts(pc)
        if not ALLOWED[op]:
            raise Refused(f"the instruction {op}")
        if op == LOADK:
            k = self.f.code[pc] >> 16
            x = self.image.constants[k]
            if not isinstance(x, (int, float)) or k not in self.image.raw and isinstance(x, int) and not -(1 << 62) <= x < 1 << 62:
                raise Refused("a constant that is an object")
        if op == GETF and not self.plain_class(b):
            raise Refused("a field of an object that has them elsewhere")
        if op == IS:  # (of two objects of which nothing is known, both may be types: the VM compares what is in them)
            self.words(b, c)
        super().step(pc)
        if op == DYN and self.f.code[pc + 1] & 255 != D_LEN:
            raise Refused("a dynamic operation")
        if op == DYN and self.k.all[self.get(b)][0] != im.LIST:
            raise Refused("the length of an Any")
        if op == DYN2:
            if not self.numbers(self.get(b), self.get(c)) or not D_EQ <= self.dynamic_op(pc) <= D_GE and self.regs[a] == K_ANY:
                raise Refused("a dynamic operation on what is no number")
        if op == UNBOX and (self.get(b) == K_ANY or self.regs[a] != self.get(b) and not (self.regs[a] <= K_INT and self.get(b) <= K_INT)):
            raise Refused("an Any as another type")
        if op == BOX and self.type_in(pc) not in [im.INT, im.FLOAT, im.BOOL]:
            raise Refused("a value that is made an Any")

    def plain_class(self, r: int) -> bool:
        """Whether the fields of the object in register r start where most objects' do: not an exception's or a host class's."""
        t = self.type_of(r)
        if t[0] == im.OPT:
            t = self.k.all[self.k.at(t[1])]
        if self.header == 0 or t[0] != im.CLASS or t[1] >= len(self.image.classrefs):
            return False
        name = self.image.classrefs[t[1]]
        while name in self.image.classes:
            name = self.image.classes[name].base
        return name == ""

    def words(self, b: int, c: int) -> bool:
        """IS: whether it compares the two words; else they are known to differ."""
        t, u = self.get(b), self.get(c)
        if t == K_NONE or u == K_NONE:
            other = u if t == K_NONE else t
            if other <= K_BOOL:
                r = c if t == K_NONE else b
                if self.known[self.pc][r] != K_ANY and self.known[self.pc][r] != UNSET:
                    raise Refused("a number that may be None")
                return False
            return True
        if t <= K_BOOL or u <= K_BOOL or t in [K_ANY, K_OBJECT] and u in [K_ANY, K_OBJECT]:
            raise Refused("whether two things that may be types are one")
        return True

    def types(self) -> None:
        for s in self.starts:
            self.before[s] = []
        self.before[self.entry] = [list(self.regs)]
        todo = [(self.entry, 0)]
        while todo:
            s, v = todo.pop()
            self.regs = list(self.before[s][v])
            pcs = self.block(s)
            gone = False
            for pc in pcs:
                self.pc = pc
                if self.stop[pc]:
                    gone = True
                    break
                try:
                    self.step(pc)
                except Refused:
                    self.stop[pc] = gone = True
                    break
            if gone:
                continue
            after = self.regs
            for to in self.ends(pcs[-1]):
                if self.body[to]:
                    k = self.reach(to, after)
                    if k >= 0:
                        todo.append((to, k))

    # ---- ways out

    def leaves(self, pc: int, kinds: list[int], counts: bool) -> Way:
        w = Way(pc, self.b.block([]), list(self.env), list(kinds), counts)
        self.out.append(w)
        return w

    def fails(self) -> Way:
        if self.failed is None:
            self.failed = self.leaves(self.pc, self.regs, True)
        return self.failed

    def place(self, which: int) -> int:
        return self.b.symbol(T_PTR, PLACES[which])

    def forces(self) -> bool:
        return self.fail == -2 or self.guards == self.fail

    def force(self, failed: int) -> int:
        """A test: `failed`, or it is this guard's turn."""
        n = self.core("load word", [self.place(COUNT)])
        self.core("store word", [self.core("add", [n, self.b.number(T_I64, 1)]), self.place(COUNT)])
        turn = self.core("none of", [self.core("and", [n, self.b.number(T_I64, self.every - 1)]), self.b.number(T_I64, 0)])
        return self.core("or", [failed, turn])

    def tested(self, name: str, args: list[int]) -> list[int]:
        way = self.fails()
        if self.forces():
            out = self.op(name, args)
            self.guard(out.pop())
            return out
        self.guards += 1
        return self.op(name, args, way.block)

    def guard(self, failed: int) -> None:
        way = self.fails()
        if self.forces():
            failed = self.force(failed)
        self.guards += 1
        _, on = self.b.branch(failed, way.block, [], -1, [])
        self.b.enter([on] if on >= 0 else [], [], 0)

    def edge(self, to: int) -> tuple[int, int, list[int]]:
        if self.body[to]:
            return super().edge(to)
        nothing: list[int] = []
        return self.leaves(to, self.regs_after, False).block, -1, nothing

    def note(self, to: int, k: int, e: int) -> None:
        if k >= 0:
            super().note(to, k, e)

    def convert(self, x: int, t: int, to: int) -> int:
        if to == K_ANY and t <= K_INT:  # (it was tested where it was made)
            return self.op("py::any::of_small", [x])[0]
        return super().convert(x, t, to)

    def core_shape(self, name: str) -> int:
        kit = self.kit
        i64 = kit.types[T_I64]
        if name in ["add", "and"]:
            return kit.simple(name, i64, [T_I64, T_I64], [T_I64])
        if name == "none of":
            return kit.simple("icmp", i64, [T_I64, T_I64], [T_I8], "eq")
        if name == "not below":
            return kit.simple("icmp", i64, [T_I64, T_I64], [T_I8], "sge")
        if name == "word of":
            return kit.simple("ptoi", i64, [T_PTR], [T_I64])
        if name == "load byte":
            return kit.simple("load", kit.types[T_I8], [T_PTR], [T_I8])
        return super().core_shape(name)

    # ---- the instructions

    def one(self, pc: int) -> None:
        op, a, _, _ = self.parts(pc)
        if op == BOX or op == DYN2:
            self.fails()  # (with what the registers hold before)
        if op == IS:
            _, _, b, c = self.parts(pc)
            same = self.b.number(T_I8, 0)
            if self.words(b, c):
                same = self.core("none of", [self.as_word(b), self.as_word(c)])
            self.env[a] = same
            return
        if op == NOTNONE:
            if self.get(a) == K_NONE or self.get(a) > K_BOOL:
                self.guard(self.core("none of", [self.as_word(a), self.b.number(T_I64, 0)]))
            return
        super().one(pc)
        # an int that goes where the VM has an Any: it has to fit one
        if (op == BOX or op == DYN2) and self.regs_after[a] <= K_INT and self.regs_after[a] >= 0:
            self.env[a] = self.tested("py::int::try_short", [self.env[a]])[0]

    def as_word(self, r: int) -> int:
        """What the VM's register r would hold, of a None, an Any or an object."""
        t = self.get(r)
        if t == K_NONE:
            return self.b.number(T_I64, 0)
        return self.have(r) if t == K_ANY else self.core("word of", [self.have(r)])

    def poll(self, pc: int) -> None:
        """At a loop's head: leaves where the VM has something to do."""
        way = self.leaves(pc, self.regs, False)
        for which in [INTERRUPT, TO_STEP]:
            if which == INTERRUPT:
                asked = self.core("load byte", [self.place(which)])
            else:
                asked = self.core("not below", [self.core("load word", [self.place(which)]), self.b.number(T_I64, 0)])
            _, on = self.b.branch(asked, way.block, [], -1, [])
            self.b.enter([on] if on >= 0 else [], [], 0)

    def load(self, r: int, t: int) -> int:
        """What VM register r holds, of type t."""
        at = self.core("ptradd", [self.file, self.b.number(T_I64, 8 * r)])
        if t == K_FLOAT:
            return self.core("load float", [at])
        x = self.core("load word", [at])
        return self.core("set", [x, self.b.number(T_I64, 0)]) if t == K_BOOL else x

    def begin(self, first: list[int]) -> None:
        """Reads the registers, and tests what is taken for granted of them."""
        self.regs = [UNSET] * len(first)
        self.env = [-1] * len(first)
        self.pc = self.entry
        for r in range(len(first)):
            t = first[r]
            if t == UNSET:
                continue
            boxed = self.known[self.entry][r] == K_ANY
            x = self.load(r, K_ANY if boxed else t)
            self.loaded[r] = x
            if boxed and t <= K_FLOAT:
                # (for the way out it is what it was: a register that is not changed is not written)
                x = self.tested("py::any::try_int" if t == K_SMALL else "py::any::try_float", [x])[0]
                self.loaded[r] = x
            elif t == K_SMALL:
                self.tested("py::int::large", [x])
            self.env[r] = x
            self.regs[r] = t

    def build(self) -> Flat:
        """Raises Refused where an instruction turns out not to be taken: `stop` says which, and it can be begun again."""
        self.decode()
        self.flow.at, self.flow.starts = self.at, self.starts
        self.liveness()
        caught = 0
        for h in self.f.handlers:  # (what a handler reads is wanted wherever the loop is left)
            caught |= self.live[h.target]
        if caught:
            self.live = [x | caught for x in self.live]
        self.find_twins()
        self.find_loop()
        first = [self.kind_now(r) for r in range(self.f.nregs)]
        self.regs = list(first)
        self.types()
        m = self.b
        m.start(m.block([]))
        self.file = m.fresh(T_PTR)
        m.params = [self.file]
        m.results = [T_I64]
        for s in self.starts:
            self.made[s] = [-1] * len(self.before[s])
            some: list[list[int]] = []
            for _ in self.before[s]:
                none: list[int] = []
                some.append(none)
            self.ways[s] = some
        self.begin(first)
        self.regs_after = list(first)
        self.failed = None
        self.go(self.entry)
        for s in self.starts:
            if not self.body[s]:
                continue
            for v in range(len(self.before[s])):
                if self.enter(s, v):
                    self.fill(s)
        for w in self.out:
            m.start(w.block)
            args = [m.find(x) for x in w.env if x >= 0]
            m.inst(self.kit.unreachable, args)
            m.here = -1
        reduce_params(m)
        return m

    def fill(self, s: int) -> None:
        pcs = self.block(s)
        if self.headed[s]:
            self.pc = s
            self.poll(s)
        for pc in pcs:
            self.pc = pc
            self.failed = None
            if self.stop[pc]:
                # (it counts as a guard does: code that is left all the time is slower than none)
                self.b.go(self.leaves(pc, self.regs, True).block, [])
                return
            was = list(self.regs)
            self.step(pc)
            self.regs_after, self.regs = self.regs, was
            try:
                self.one(pc)
            except Refused:
                self.stop[pc] = True
                raise
            self.regs = self.regs_after
        if self.jump(pcs[-1]) < 0 and self.f.code[pcs[-1]] & 255 not in LEAVES:
            self.pc = pcs[-1]
            self.go(self.at[pcs[-1]])

    def write_ways(self) -> None:
        """Behind each way out: the registers that were changed and are read later, and the pc."""
        m = self.b
        for w in self.out:
            if w.block not in m.order:
                continue
            held = m.args[m.insts[w.block].pop()]
            m.here = w.block
            if w.counts:
                at = self.place(FAILS)
                self.core("store word", [self.core("add", [self.core("load word", [at]), m.number(T_I64, -1)]), at])
            plain = self.known[w.pc]
            k = 0
            lost = self.lose
            for r in range(len(w.env)):
                if w.env[r] < 0:
                    if w.kinds[r] == K_NONE and self.live[w.pc] >> r & 1:
                        at = self.core("ptradd", [self.file, m.number(T_I64, 8 * r)])
                        self.core("store word", [m.number(T_I64, 0), at])
                    continue
                x = held[k]
                k += 1
                if not self.live[w.pc] >> r & 1 or m.find(w.env[r]) == m.find(self.loaded[r]) and self.loaded[r] >= 0:
                    continue
                if lost:
                    lost = False
                    continue
                at = self.core("ptradd", [self.file, m.number(T_I64, 8 * r)])
                self.write(x, w.kinds[r], plain[r], at)
            for r, q in self.twins.get(w.pc, []):
                at = self.core("ptradd", [self.file, m.number(T_I64, 8 * r)])
                if w.env[q] >= 0:
                    self.write(held[sum([1 for x in w.env[:q] if x >= 0])], w.kinds[q], plain[q], at)
                elif w.kinds[q] == K_NONE:
                    self.core("store word", [m.number(T_I64, 0), at])
            m.give([m.number(T_I64, w.pc)])

    def write(self, x: int, t: int, to: int, at: int) -> None:
        """A value into a VM register whose type is `to`."""
        if t == UNSET:
            raise Refused("a register that holds nothing")
        if t == K_OBJECT or self.k.mir[t] == self.k.ref or t == K_ANY:
            self.core("store word", [x, at])
        elif to == K_ANY:
            self.core("store word", [self.convert(x, t, to), at])
        elif to == UNSET or to == K_CLASH:
            return  # (nothing can read it)
        elif self.k.mir[to] != self.k.mir[t]:
            raise Refused("a register whose type is not known where the loop is left")
        elif t == K_FLOAT:
            self.core("store float", [x, at])
        elif t == K_BOOL:
            self.core("store word", [self.core("select", [x, self.b.number(T_I64, 2), self.b.number(T_I64, 0)]), at])
        else:
            self.core("store word", [x, at])

    def finished(self) -> Flat:
        f = self.build()
        r = find_ranges(f)
        self.write_ways()
        assert r.now >= -1
        tidy(f)
        g = f.graph()
        if not any([g.back_edge(p, b) for b in g.order for p in g.preds[b]]):
            raise Refused("a loop that is always left")
        return f


class Session:
    """The compiler as the VM holds it: the images it was shown, by number."""

    def __init__(self) -> None:
        self.table = core_table()
        extend(self.table)
        self.images: list[Kinds] = []
        self.known: list[dict[str, list[list[int]]]] = []  # by image and function: the registers' types before each instruction
        self.said = ""  # why the last loop was refused
        self.guards = 0

    def open(self, data: bytes) -> int:
        self.images.append(Kinds(read_image(data), self.table))
        self.known.append({})
        return len(self.images) - 1

    def types(self, number: int, func: Func) -> list[list[int]]:
        """The types of the general form, which are what the VM's registers hold."""
        have = self.known[number]
        if func.name in have:
            return have[func.name]
        kinds = self.images[number]
        flow = Flow(kinds.image, func, kinds.image.signatures)
        flow.run()
        none: list[int] = []
        out = [none] * len(func.code)
        ask = Front(kinds, func, False, -1, False)
        ask.decode()
        for pc in range(len(func.code)):
            if ask.at[pc] >= 0:
                ask.masks[pc] = ask.read_mask(pc)
        for s in flow.before:
            flow.regs = dict(flow.before[s])
            for pc in flow.block(s):
                regs = [UNSET] * func.nregs
                for r in flow.regs:
                    t = flow.regs[r]
                    regs[r] = kinds.of(t)
                out[pc] = regs
                flow.step(pc)
                w = func.code[pc]
                if w & 255 == LOADK and w >> 16 in kinds.image.raw and ask.wants_any(pc):
                    flow.regs[w >> 8 & 255] = T_ANY
        have[func.name] = out
        return out

    def unit(self, number: int, name: str, head: int, held: list[int], fail: int, every: int, versions: int, lose: bool, fields: int) -> Flat | None:
        kinds = self.images[number]
        func = kinds.image.functions[name]
        if func.nregs > MOST:
            self.said = "many registers"
            return None
        known = self.types(number, func)
        self.said = ""
        if not known[head]:
            self.said = "nothing leads there"
            return None
        stop = [False] * len(func.code)
        for _ in range(FEW):
            u = Unit(kinds, func, head, known, held, fail, every, fields)
            u.stop = stop
            u.versions = versions
            u.lose = lose
            before = sum([1 for x in stop if x])
            try:
                f = u.finished()
                self.guards = u.guards
                return f
            except Refused as e:
                self.said = str(e)
            except MirError as e:
                self.said = str(e)
                return None
            if sum([1 for x in stop if x]) == before or stop[head]:
                return None
        return None

    def compile(self, number: int, name: str, head: int, held: list[int], fail: int, every: int, registers: int, lose: bool, fields: int) -> list[int]:
        """The guards, how many places want an address, each of these and which one (PLACES); then the bytes. []: the loop is not taken.
        `lose`: a test, in which each way out forgets a register. `fields`: see Unit."""
        code = b""
        symbols: list[tuple[int, str]] = []
        for versions in [VERSIONS, 1]:  # (blocks of several versions may make a loop with two ways in)
            f = self.unit(number, name, head, held, fail, every, versions, lose, fields)
            if f is None:
                return []
            try:
                code, _, symbols = compile_flat([f], registers)
                break
            except NoCode as e:
                self.said = str(e)
        if not code:
            return []
        out = [self.guards, len(symbols)]
        for at, symbol in symbols:
            out += [at, PLACES.index(symbol)]
        for b in code:
            out.append(b)
        return out
