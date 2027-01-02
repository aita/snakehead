# SPDX-License-Identifier: MIT
"""A loop of the VM's bytecode as a unit that the VM enters at the loop's head: `fn(registers) -> pc`.

It is the guarded form of `front.py` for the instructions of one loop, and differs in how it begins and ends:

- **it begins** with what the VM's registers hold there. An `Any` is taken to be of the type it has at that moment, and tested;
  What an `Any` is that comes from a list, a field or a global is not known then: the code records such a word (SEEN), and where that is
  wanted, it is left at once and made anew with what was recorded;
- **it ends** by writing back the registers that it changed, and gives the pc from which the interpreter goes on: where a test fails, where the
  loop is left, at an instruction that is not taken (ALLOWED), and at a loop's head where the VM wants a safe point.

**It calls nothing and makes no object**, so the collector does nothing while it runs: a reference is stored as any word is, and code that
stores one tells the collector while that marks (`shade`).

**A whole function is a unit too** (docs/design/mir-functions.md): `fn(registers, frame, arguments) -> result, status`. Units call each other so;
what the registers and the frame would be are places where nothing is written until one is left. Then each writes its own, the innermost first.
What the VM enters is `entry`, which reads the arguments from the registers.  An int that goes to a register of `Any`s is tested to have 48 bits, since a larger one would have to be an object.
"""

from __future__ import annotations

from snkbe.either import fewer_branches
from snkbe.flat import FLOAT, INT, SYM, Flat, float_word
from snkbe.layout import MirError
from snkbe.loads import forward_loads
from snkbe.ranges import find_ranges
from snkbe.shape import T_F64, T_I8, T_I64, T_PTR
from snkbe.table import core_table
from snkbe.tidy import drop_unused, go_past, reduce_params, tidy
from snkbe.truths import words_for_truths
from snkpy import image as im
from snkpy.flow import Flow
from snkpy.front import D_BUILTIN, D_EQ, D_GE, D_IADD, D_ITEM, D_LEN, D_MOD, VERSIONS, WRITES, Front, Refused
from snkpy.image import Func, read_image
from snkpy.kinds import *
from snkpy.inline import LONGEST, Inliner
from snkpy.natives import passed, read_signatures
from snkpy.opcodes import *
from snkpy.ops import extend
from snkgen.target import Refused as NoCode
from snkx64.emit import compile_flat

ALLOWED = [False] * 256
for number in [NOP, MOV, LOADK, LOADI, LOADB, ADDI, SUBI, MULI, FDIVI, MODI, BAND, BOR, BXOR, NEGI, INVI, ADDF, SUBF, MULF, DIVF, NEGF]:
    ALLOWED[number] = True
for number in [I2F, NOT, JMP, JT, JF, LOOP, FORLT, FORGT, BOX, UNBOX, ANYIS, DYN, DYN2, CMPIF, ABSF, LLEN, LGETI, LGETF, LGETB, LGETR, LOADNIL, IS, GETF, NOTNONE]:
    ALLOWED[number] = True
for number in [GETFC, SETF, SETFS, TGET, GETG, SETG, CHECK, DYNTO, LGET, LSET, LAPPEND, LSETI, LSETR, SHL, SHR, DIVI, TRUTH, EQT, INTO, *range(LAPPENDI, LAPPENDR + 1)]:
    ALLOWED[number] = True
for number in [LSETF, LSETB, *range(EQI, GEF + 1), *range(JFEQI, JFGEF + 1)]:
    ALLOWED[number] = True

# Instructions that a function of the VM's does (mir.inc, mir_do), as it does them for the interpreter: none runs code of the program, so
# the collector does nothing meanwhile (`helped` says for which types)
HELPED = [False] * 256
for number in [NEW, NEWLIST, NEWTUP, NEWDICT, STRLEN, SGET, CONCAT, STRMUL, SLICE, SIN, JOIN, TOSTR, REPR, FIXED, LSLICE, EQS, NES, LTS, LES, GTS, GES]:
    HELPED[number] = ALLOWED[number] = True
for number in [DLEN, DGET, DSET, DIN, LIN, ISINST, POWI, POWF, FDIVF, MODF, PARSEI, PARSEF, F2I, CALLN, FUNC, BIND, BINDV]:
    HELPED[number] = ALLOWED[number] = True

# dynamic operations (runtime/include/snakehead/dynamic.hpp, Op)
D_IS, D_ISNOT, D_NEG, D_TRUTH, D_GETATTR, D_SETATTR, D_METHOD, D_CALL, D_SETITEM = 21, 22, 23, 27, 34, 35, 36, 37, 39
D_UNPACK = 48
D_IN, D_NOTIN, D_MINUS, D_INT, D_FLOAT, D_POW = 19, 20, 23, 31, 32, 7
D_ITER = 43
OF_VM = [3, *range(7, 13), D_IN, D_NOTIN, 23, 24, 25, 26, 29, 30, D_INT, D_FLOAT, 33, 40, 42, 43, 44, 45, 46, 47]  # @, ** .. ^, in, not in, -x, +x, ~x, abs, str, repr, int, float, format, a list of, next, iter, slices, del
BUILTINS = ["tuple", "list", "range", "dict", "frozenset", "sorted", "sum", "min", "max", "any", "all", "abs", "divmod", "enumerate", "zip", "reversed", "map", "filter", "ord", "chr", "hash", "round"]  # what the VM calls, whose result is an Any
UNBOUND = 4  # the word of a local of dynamic code that is not set yet
FLOAT_READERS = [*range(ADDF, DIVF + 1), *range(EQF, GEF + 1), *range(JFEQF, JFGEF + 1), NEGF, ABSF, POWF, FDIVF, MODF, F2I, LSETF, LAPPENDF]
# the VM's variables that the code reads and writes, in the order in which the VM gives their addresses
for number in [CALL, CALLV, CALLF, RET, RET0, ABSI]:
    ALLOWED[number] = True
ALLOWED[RESUME] = ALLOWED[GEN] = ALLOWED[YIELD] = ALLOWED[APPEND] = ALLOWED[SHARE] = True
PLACES = ["vm.interrupt", "vm.to_step", "vm.fails", "vm.count", "vm.marking", "vm.words", "vm.last", "vm.nframes", "vm.frame_last", "vm.regs_end", "vm.regs_used", "vm.do", "vm.do_apart", "vm.unit_last", "vm.left", "vm.loop", "vm.unbox", "vm.shade", "vm.eqt", "vm.str", "vm.dyn", "vm.target", "vm.param", "vm.box", "vm.epoch", "vm.function", "vm.dyn_changes", "vm.closed", "vm.outside", "vm.records", "vm.notes", "vm.object_target"]
INTERRUPT, TO_STEP, FAILS, COUNT, MARKING, WORDS, LAST, NFRAMES, FRAME_LAST, REGS_END, REGS_USED, DO, DO_APART, UNIT_LAST, LEFT, THIS, UNBOXES, SHADE, EQUAL, TEXT, DYNAMIC, TARGET, PARAM, BOXES, EPOCH, FN_TYPE, DYN_CHANGES, CLOSED, OUTSIDE, RECORDS, NOTES, OBJECT_TARGET = range(32)
NEAR_PLACES = [x for x in PLACES if x not in ["vm.fails", "vm.last", "vm.loop", "vm.words", "vm.function"]]  # the VM's own variables and functions
# functions of the VM's that take values, for what the VM's natives would do with registers (mir.inc)
QUICK = 60
Q_SLICE, Q_COPY, Q_EXTEND, Q_SET_SLICE, Q_POP, Q_INSERT, Q_METHOD, Q_ITERATOR, Q_GENERATOR, Q_GEN_END, Q_HANDLING, Q_BOX, Q_POW, Q_TO_INT, Q_BITS, Q_RANDOM, Q_STEP, Q_FILL, Q_SPLICE, Q_TUPLE_OF, Q_NEW_SET, Q_SET, Q_SQUARE, Q_WALK, Q_APPEND, Q_SHARE, Q_DICT, Q_DICT_STRS, Q_SET_ADD, THROWN = range(QUICK, QUICK + 30)
NEAR_QUICK = [f"vm {k}" for k in [*range(QUICK, Q_METHOD + 1), Q_GEN_END, Q_BOX, Q_POW, Q_TO_INT, Q_BITS, Q_RANDOM, Q_FILL, Q_SPLICE, Q_TUPLE_OF, Q_NEW_SET, Q_SQUARE, Q_WALK, Q_APPEND, Q_SHARE, Q_SET_ADD]]
METHODS = {"add": 1, "append": 2, "pop": 3, "remove": 4}  # of the VM's own sets and lists
PURE = [MOV, LOADK, LOADI, LOADNIL, LOADB, ADDI, SUBI, NEGI, LLEN]  # what may stand between the operations on a list that is not made (held_from)
MOST_HELD = 4  # such lists at once
SEEN = 32  # and up: the slots for the words of Anys
GLOBAL = 100  # and up: the slots of the image's globals
CONSTANT = 1 << 20  # and up: those of its constants
SPLICES = 1 << 39  # and up: a slice stored in another, by its flags (mir.inc, mir_splice_of)
FUNCTION = 1 << 40  # and up: its functions' records, and
NEGATIVE = 1 << 45  # with a pc: ... that an index was negative there, or none of the list's
AVOID = 1 << 46  # with a pc: ... that the unit was left for good there, in a body that went in
NO_MORE = -1  # in what is known: nothing is asked for
RAISING = 1 << 41  # where a unit was left last: by exceptions, too often (mir.inc, mir_raising)
GENERAL = -2  # ... the unit was left for good before an operation of Anys: the VM may do them
MET = 1 << 44  # with a pc: in what is known, a type
MADE = 1 << 44  # and up: what new objects need: 1 << 40 times which of these
# a class's type, the free cells for its objects, a list's type by its kind, that of a list's items' block, the free cells of a size; type.ref(n)
# and that as an Any; a function as a value; what a tuple of a type has behind its number of fields, and a tuple's type;
# the default that says that an argument was left out; the free cells for an iterator of dynamic code, and the type of its ranges;
# a class's type, if a method of its name is this function (1 << 20 times the class, and the function), and the count of such changes until now;
# the type of what an Any has for a type, and for NotImplemented
MADE_TYPE, MADE_ROOM, MADE_LIST, MADE_BLOCK, MADE_CLASS, TYPE_OF, TYPE_AS_ANY, FUNCTION_VALUE, TUPLE_SHAPE, TUPLE_TYPE, OMITTED, ITERATOR_ROOM, RANGE_TYPE, METHOD_TYPE, EPOCH_NOW, BOX_TYPE, RANGE_STEPS = range(17)
CELL = 1 << 43  # and up: by pc, the types that an UNBOX met
UNIT = 1 << 42  # ... the place that says where a function's own unit is
WORD = 1 << 41  # ... a word of the code of one, 1 << 20 times the function and the word's place
ITSELF = (1 << 20) - 1  # the function that the loop is in
FRAME = 48  # a frame of the VM's: the function, where it goes on, its registers, the result's register, a generator, where it returns to
FN_SIZE = 64  # a function value's, before what it holds of others' variables (makes_other)
GONE = 1 << 33  # in a status: the unit was left (beside the pc and 1 << 32, that an exception is on its way)
OTHER = 1 << 35  # ... of a unit for Anys: with nothing done, as an argument is not what the function takes
BOXRET = 8 << 16  # a frame's mode, beside its result's register: the result is made an Any
OPER = 10 << 16  # ... and it is an operator's method: NotImplemented is no result
DONE = 1 << 34  # what the VM gets of a function that came to its end
NESTED = 1000  # units that may be under way at once: the native stack is not without end
ENDS = 1 << 36  # ... of a generator's: it came to its end
G_PC, G_STATE, G_EXC, G_CALLER, G_NONE = 16, 24, 32, 40, 48  # in a generator: where it is, 1 << 32 times how many registers it has and 1 << 48 times
# the one that gets what is sent; its state; the exception that it handles, and its resumer's; whether None was sent
MOST_YIELDS = 24
MOST_ASKED = 2  # classes that isinstance() compares with by itself
MOST_SEEN = 28  # Anys of one loop whose type is recorded
MOST = 62  # registers: a set of them is one int, which may have 64 bits only
MOST_FIELDS, MOST_ITEMS = 14, 14  # of an object or a list that the code makes itself
FEW = 8  # so often a unit is begun again without an instruction that turned out not to be taken


class Way:
    """A way out of the unit."""

    def __init__(self, pc: int, block: int, env: list[int], kinds: list[int], counts: bool) -> None:
        self.pc = pc
        self.block = block
        self.env = env
        self.kinds = kinds
        self.counts = counts  # a guard that failed, or an instruction that is not taken
        self.raises = False  # an exception is on its way
        self.asks = False  # ... for which it might be enough to know what was recorded
        self.throws = False  # the instruction there raises: these are counted by themselves
        self.status = -1  # it leaves from a call at `pc`, whose function was left: what that said
        self.window = -1  # ... the first register of that function
        self.mode = 0  # ... its frame's
        self.last = pc  # what the VM is told of where it was left
        self.gen = -1  # ... the generator that it is
        self.absent = -1  # it leaves before a call of this function (its record's address), which has no unit


class Unit(Front):
    def __init__(self, kinds: Kinds, func: Func, head: int, known: list[list[int]], held: list[int], fail: int, every: int, layout: int, seen: dict[int, int], forms: dict[str, list[int]], inliner: Inliner) -> None:
        """`head`: -1: the whole function. `forms`: by name, the types of the parameters of functions that are called. `known`: the types of the registers before each instruction; `held`: what the registers hold now, a word each. A test: guard
        `fail` (-2: each) fails every so many times, a power of two. `layout`: where an object's fields start (0: that depends), 256 times where a generator has its registers, 65536 times where a class has the
        number of its field "<set>", 1 << 32 times where it has its methods. `seen`: by pc, an Any's word that was met there."""
        super().__init__(kinds, func, True, head, False)
        self.gen = head < 0 and func.code[0] & 255 == GEN  # a generator, from any yield to the next: `unit(registers, frame, generator)`
        self.own = -1  # ... that generator
        self.held_there: dict[int, int] = {}  # by value: the register in which the generator has it
        self.known = self.plain = known
        self.tells_lost = True
        self.now = held
        self.fail = fail
        self.every = every
        self.body: list[bool] = []  # by pc: a block of the loop begins there
        self.stop: list[str] = [""] * len(func.code)  # why it is not taken: the unit is left before it
        self.stopped: dict[str, bool] = {}  # ... and with what in the registers that it reads: with something else it may be
        self.apart_to = -1  # the last instruction that takes a value of what was taken apart (unpack),
        self.apart_items: list[int] = []  # ... the values,
        self.apart_ways: dict[int, Way] = {}  # ... and by instruction where a guard on one leaves
        self.dirty = 0  # the VM's registers that are written on the way: what they held at first is not there any more
        self.touched = 0  # the registers that the loop reads or writes
        self.loaded = [-1] * func.nregs  # what they held at first
        self.twins: dict[int, list[tuple[int, int]]] = {}  # by pc: registers that nothing reads, and one that holds the same
        self.out: list[Way] = []
        self.failed: Way | None = None  # of the instruction at hand
        self.file = -1  # the VM's registers
        self.lose = False
        self.int = K_SMALL
        self.header = layout & 0xFF
        self.gen_header = layout >> 8 & 0xFF  # where a generator has its registers
        self.set_slot = layout >> 16 & 0xFFFF
        self.vtable = layout >> 32 & 0xFFFF
        self.unit_at = layout >> 48  # where a function's record has its unit; its form is 16 bytes further
        self.frame = -1  # the VM's, of the function
        self.seen_words = seen  # (and MET and a pc: the type that all had that an UNBOX met; 0: not all)
        self.settles = NO_MORE not in seen  # it is made anew once it has recorded enough
        self.recorded: list[int] = []  # the pcs whose words are recorded
        self.forms = forms
        self.inliner = inliner
        self.result = self.k.at(func.result)
        self.calls = False  # it calls another unit
        self.cold: list[int] = []  # the ways to a call that the VM makes, each with the function
        self.other = -1  # the function that may have refused what it was given
        self.loops: list[bool] = []  # by pc: a loop's head
        self.catches = 0  # how many values of the function around it a function value of it holds: whoever calls it puts them behind the parameters
        self.general = False  # an operation of Anys whose types were not told may be the VM's: there is no more to learn
        self.wants_general = False  # ... and there is one
        self.returns = False  # it comes to its end
        self.done_here: list[int] = []  # ways with what a call gives, and a status of 0, where a function of the VM's did it
        self.redo: Way | None = None  # where the first operation on a list that is not made is left before: the next ones leave there too
        self.redo_to = -1  # ... up to this instruction
        self.unmade: dict[int, int] = {}  # by pc: which such list a slice becomes
        self.splices: dict[int, int] = {}  # by the pc of a slice's store: that of the slice, if that is all that is stored
        self.lent: dict[int, list[int]] = {}  # by the pc of such a slice: its list, the bounds and the step, the flags; nothing is done for it before the store

    # ---- which blocks

    def decode(self) -> None:
        super().decode()
        if self.gen:
            for pc in range(len(self.f.code)):
                if self.at[pc] >= 0 and self.f.code[pc] & 255 in [GEN, YIELD]:
                    self.is_start[self.at[pc]] = True
            self.starts = [s for s in range(len(self.f.code)) if self.is_start[s]]

    def read_mask(self, pc: int) -> int:
        """Of a body's block that ends in a `raise` (HALT) what the VM reads as it goes on there. Where nothing handles the exception, the
        registers of who called are not read again."""
        if self.f.code[pc] & 255 != HALT or self.f.handlers or not self.f.regions or self.f.region(pc) < 0:
            return super().read_mask(pc)
        into = self.f.regions[self.f.region(pc)]
        ask = Front(self.k, self.image.functions[into.name])
        ask.decode()
        out = 0
        for own in reversed(ask.block(pc - into.start)):
            for r in [*ask.beside(own), ask.writes(own)]:
                if r >= 0:
                    out &= ~(1 << r)
            out |= ask.read_mask(own)
        return out << into.shift

    def find_twins(self) -> None:
        """Today's JIT goes on behind the way out with a value that it keeps in the processor's registers, and takes it from any of the VM's
        registers that a MOV gave it: one that nothing reads later too. So such a one has to be written."""
        n = len(self.f.code)
        led = [False] * (n + 1)
        for pc in range(n):
            if self.at[pc] >= 0 and self.jump(pc) >= 0:
                led[self.jump(pc)] = True
        for x in self.f.regions:
            led[x.start] = True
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
            for r in self.beside(pc):
                groups = [[x for x in g if x != r] for g in groups]
            base = self.window(pc)
            if base >= 0:  # (what is behind the arguments is the other function's)
                groups = [[r for r in g if r < base] for g in groups]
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
        """The blocks that lead back to the head without passing it: by a jump up, else the head is reached anew by a loop around it."""
        n = len(self.f.code)
        ways: dict[int, list[int]] = {s: [] for s in self.starts}
        for s in self.starts:
            for to in self.ends(self.block(s)[-1]):
                ways[to].append(s)
        inside = self.reached()
        if self.whole:
            self.body = inside
            self.touched = (1 << self.f.nregs) - 1
            return
        self.body = [False] * (n + 1)
        self.body[self.entry] = True
        todo = [s for s in ways[self.entry] if inside[s] and s >= self.entry]
        while todo:
            s = todo.pop()
            if not self.body[s]:
                self.body[s] = True
                todo += [p for p in ways[s] if inside[p]]
        for s in self.starts:
            if self.body[s]:
                for pc in self.block(s):
                    self.touched |= self.masks[pc]
                    for w in [*self.beside(pc), self.writes(pc)]:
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

    def window(self, pc: int) -> int:
        """The first register of the function that an instruction calls; -1: it calls none."""
        op, a, b, _ = self.parts(pc)
        if op == CALL or op == CALLV:
            return a
        if op == CALLF:
            return a + 1
        if op == DYN and self.f.code[pc + 1] & 255 in [D_METHOD, D_CALL]:
            return b
        if op == DYN2 and len(self.inliner.having(operator(self.f.code[pc + 1]))) > 0:
            return self.above(pc)
        if op == RESUME and self.f.code[pc + 1] & 127 != 5:
            return self.above(pc)
        return -1

    def above(self, pc: int) -> int:
        """The first register behind those of the function that the instruction is in, as the VM has it (not behind what went in)."""
        regions = self.open_at(pc)
        return self.f.regions[regions[-1]].shift + self.f.regions[regions[-1]].nregs if regions else self.image.functions[self.f.name].nregs

    def kind_now(self, r: int) -> int:
        """What register r is taken to hold at the head."""
        if r >= len(self.now) or not self.touched >> r & 1 or not self.live[self.entry] >> r & 1:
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
        self.pc = pc
        if not ALLOWED[op]:
            raise Refused(f"the instruction {op}")
        held_before = self.regs[a] if a < len(self.regs) else UNSET
        if op == LOADK:
            k = self.f.code[pc] >> 16
            if self.large(k):
                self.regs[a] = K_INT
                return
        if op in [GETF, GETFC] and not self.plain_class(b) or op in [SETF, SETFS] and not self.plain_class(a):
            raise Refused("a field of an object that has them elsewhere")
        if op == LOADI and a in self.rooms(pc):
            self.regs[a] = K_OBJECT
            return
        if op == SHARE or op == APPEND:
            if self.get(a) != K_STR or op == APPEND and self.get(b) != K_STR or self.get(self.beside(pc)[0]) != K_OBJECT:
                raise Refused("a str that grows and is not known to be one")
            self.regs[self.beside(pc)[0]] = K_OBJECT
            return
        if op == CALLN and self.f.code[pc + 1] == self.walk:
            self.regs[a] = self.regs[a + 1] = self.regs[a + 2] = K_SMALL
            for r, t, at in self.walked(pc):
                self.regs[r] = self.kind_met(at, t)
            return
        how = self.by_any(pc)
        if how != UNSET:
            self.regs[a] = how
            if how == K_ANY and pc in self.seen_words:
                held = self.inside(self.seen_words[pc])[0]
                # (a bool or None says little: the next is often another)
                self.regs[a] = K_SMALL if held == K_INT else K_ANY if held in [K_BOOL, K_NONE] else held
            return
        if op == RESUME:
            self.regs[a], self.regs[a + 1] = self.stepped(pc), K_BOOL
            return
        if op == INTO:  # (an object of which nothing is known here is what the function takes)
            into = self.f.regions[self.f.region(self.jump(pc))]
            for i in range(len(into.params)):
                if self.regs[into.shift + i] == K_OBJECT and into.params[i] >= 0 and self.k.mir[self.k.at(into.params[i])] == self.k.ref:
                    self.regs[into.shift + i] = self.k.at(into.params[i])
        if op == GEN or op == YIELD:
            if not self.gen:
                raise Refused("a yield")
            if op == YIELD:
                self.get(a)
            return
        if op == UNBOX and c & 1 == 0 and self.k.at(self.f.code[pc + 1]) == K_BOOL and self.get(b) in [K_ANY, K_BOOL]:
            self.regs[a] = K_BOOL
            return
        if op == UNBOX and c & 1 == 0 and self.k.at(self.f.code[pc + 1]) in [K_INT, K_FLOAT] and self.get(b) == K_ANY:
            self.regs[a] = K_SMALL if self.k.at(self.f.code[pc + 1]) == K_INT else K_FLOAT
            return
        if op == UNBOX and c & 1 == 0 and self.is_tuple(self.k.at(self.f.code[pc + 1])) and (self.get(b) == K_ANY or self.get(b) == self.k.at(self.f.code[pc + 1])):
            self.set(a, self.k.at(self.f.code[pc + 1]))
            return
        if op == DYNTO:
            if self.image.types[self.f.code[pc + 1]] != T_ANY or self.get(b) <= K_BOOL:  # (else an Any, or an object as one)
                self.fits(self.get(b), self.f.code[pc + 1])
            self.regs[a] = self.get(b)
            return
        if op == LGET:
            self.regs[a] = K_ANY
        elif op == SHL or op == SHR or op == DIVI or op == TRUTH:
            self.regs[a] = K_BOOL if op == TRUTH else K_FLOAT if op == DIVI else K_SMALL
            if op == TRUTH and self.truth_of(pc) == 0 and (self.get(b) == K_CLASH or self.get(b) > K_ANY and self.k.mir[self.get(b)] != self.k.ref):
                raise Refused("whether an object is true that has to be asked")
        elif op == DYN2 and self.dynamic_op(pc) == D_ITEM and self.any_list(b) and self.get(c) <= K_INT:
            self.regs[a] = K_ANY
        elif op == EQT:
            self.regs[a] = K_BOOL
            if self.numbers(self.get(b), self.get(c)) and not self.f.code[pc + 1] >> 30 & 1:
                return
            t = self.f.code[pc + 1] & 0x3FFFFFFF
            if not self.simple(t) and not (self.image.types[t][0] == im.OPT and self.simple(self.image.types[t][1])) and not self.asks_eqt(pc):
                raise Refused("whether two objects are equal")
        elif op == ABSI:
            self.regs[a] = K_SMALL
        elif HELPED[op]:
            self.helped(pc)
            if WRITES[op]:
                self.set(a, self.given(pc))
        elif op == TGET:
            self.regs[a] = K_ANY if self.get(b) == K_ANY else self.given(pc)
        elif op == UNBOX and self.opens(pc):
            self.set(a, self.k.of([im.CLASS, self.f.code[pc + 1]]) if c & 1 else self.k.at(self.f.code[pc + 1]))
            return
        elif op == CALL:
            self.form(self.callee(pc))
            self.set(a, self.gives_of(self.callee(pc)))
        elif op == CALLV:
            f = self.called_by(pc)
            self.form(f)
            self.set(a, self.gives_of(f))
        elif op == CALLF:
            self.set(a, self.value_form(pc).pop())
        else:
            super().step(pc)
        if (op in [CALL, CALLV, LGET, GETF, GETFC, TGET, GETG, DGET, CALLN] or op == DYN2 and self.dynamic_op(pc) == D_ITEM) and self.regs[a] == K_ANY and pc in self.seen_words:
            # (a number only where the register is known to have an Any for the VM: it would get the number as it is else; write)
            after = self.known[self.at[pc]] if self.at[pc] < len(self.known) else []
            if after and after[a] >= 0 and self.k.all[after[a]] == UNKNOWN:
                return
            held = self.inside(self.seen_words[pc])[0]
            self.regs[a] = K_SMALL if held == K_INT else K_ANY if held in [K_BOOL, K_NONE] else held
            return
        if op in [IS, DYN, DYN2, UNBOX]:
            # (by what the operands were before it: the result may go to the register of one)
            gives, self.regs[a] = self.regs[a], held_before
            self.regs[a] = self.checks(pc, gives)
        if op == BOX and self.type_in(pc) not in [im.INT, im.FLOAT, im.BOOL]:
            raise Refused("a value that is made an Any")

    def walked(self, pc: int) -> list[tuple[int, int, int]]:
        """What a step over a dict (`dict.walk`) gives: the registers of the key and the value, their types, and the pcs by which it is kept what an Any was
        there (the second is the instruction's second word, where nothing else is)."""
        a = self.f.code[pc] >> 8 & 255
        key, value = self.flow.entry_of(self.type_of(a + 4))
        if UNKNOWN in [key, value]:
            raise Refused("a dict whose entries are not known")
        for r in range(a + 1, a + 4):
            if self.get(r) > K_INT:
                raise Refused("a place in a dict that is no int")
        return [(a + 5, self.k.of(key), pc + 1), (a + 6, self.k.of(value), pc)]

    def kind_met(self, at: int, t: int) -> int:
        """The type of what is read at a place: of an Any what was met there, if that is a number or an object."""
        if t != K_ANY or at not in self.seen_words:
            return t
        held = self.inside(self.seen_words[at])[0]
        return K_SMALL if held == K_INT else K_ANY if held in [K_BOOL, K_NONE] else held

    def walks(self, pc: int) -> None:
        """A step over a dict. Where the next entry is there it is read in the code; else a function of the VM's looks for it, and leaves the key and the value
        in the VM's registers. Where it would raise it says so, and the VM does the instruction."""
        m = self.b
        a = self.f.code[pc] >> 8 & 255
        no: list[int] = []
        zero, two = m.number(T_I64, 0), m.number(T_I64, 2)
        self.fails()
        d = self.read(a + 4, self.k.ref) if self.get(a + 4) != K_ANY else self.core("ref of", [self.have(a + 4)])
        at, left, size = self.have(a + 1), self.have(a + 2), self.have(a + 3)
        some = [(r, t, where, self.regs_after[r]) for r, t, where in self.walked(pc) if t != K_NONE]
        slow: list[int] = []
        over: list[int] = []
        there: list[int] = []
        # (how long an entry is: a dict of dynamic code has larger ones; which it is its type says)
        keys = self.k.all[self.get(a + 4)]
        key = self.image.types[keys[1]][0] if keys[0] == im.DICT else -1
        anys = self.get(a + 4) == K_ANY
        if anys or key == im.INT or key == im.STR:
            if anys or key == im.STR and self.image.types[keys[2]] == T_ANY:
                of = self.core("load word in fixed", [d])
                for which in [Q_DICT] if anys else [Q_DICT, Q_DICT_STRS]:
                    self.unless_so(self.core("is set" if anys else "none of", [of, self.core("word of", [self.place(which)])]), slow)
            used = self.core("load word in vm", [self.offset(d, 72)])
            self.unless_so(self.core("is set", [self.core("add", [used, used]), size]), slow)
            i = self.core("ashr", [at, m.number(T_I64, 1)])
            end, on = m.branch(self.core("not under", [i, self.core("load word in vm", [self.offset(d, 16)])]), -1, no, -1, no)
            over.append(end)
            m.enter([on] if on >= 0 else no, no, 0)
            self.unless_so(self.core("none of", [left, zero]), slow)
            far = self.core("shl", [i, m.number(T_I64, 5)]) if anys else self.core("add", [self.core("shl", [i, m.number(T_I64, 4)]), self.core("shl", [i, m.number(T_I64, 3)])])
            e = self.core("ptradd", [self.core("load ptr in vm", [self.offset(d, 8)]), far])
            self.unless_so(self.core("none of", [self.core("and", [self.core("load word in vm", [self.offset(e, 16)]), m.number(T_I64, 255)]), zero]), slow)
            there.append(m.go(-1, [e, self.core("add", [at, two])]))
            m.enter([x for x in slow if x >= 0], no, 0)
        regs = self.offset(self.file, 8 * a)
        found = self.runtime(f"vm {Q_WALK}", [regs, d, at, left, size], [T_PTR, T_PTR, T_I64, T_I64, T_I64], [T_I64, T_I64], ["writes(vm)"])
        self.guard(self.core("none of", [found, m.number(T_I64, 4)]))
        end, on = m.branch(self.core("none of", [found, zero]), -1, no, -1, no)
        over.append(end)
        m.enter([on] if on >= 0 else no, no, 0)
        there.append(m.go(-1, [self.offset(self.file, 8 * (a + 5)), found + 1]))
        e, on = m.enter([x for x in there if x >= 0], [T_PTR, T_I64], 2)
        got = [self.loaded_from(where, self.offset(e, 8 * (r - a - 5)), t, gives, "vm") for r, t, where, gives in some]
        here, m.here = m.here, -1
        m.enter([x for x in over if x >= 0], no, 0)
        # (where none is left the loop is over: what comes next is the branch that asks for it)
        nxt = self.at[pc]
        ends = self.f.code[nxt] & 255 == JFNEI and self.f.code[nxt] >> 8 & 255 == a and m.is_int(self.env[self.f.code[nxt] >> 16 & 255], 0)
        self.env[a], self.env[a + 1] = zero, at
        types = [self.passed(gives) if gives <= K_ANY else self.mir(gives) for _, _, _, gives in some]
        others = [self.nothing_of(t) for t in types]
        for k in range(len(some)):
            self.env[some[k][0]] = others[k]
        out = [two, on, left, *got]
        if ends:
            self.pc = nxt
            self.go(self.jump(nxt))
            self.pc = pc
            m.here = here
            out[2] = self.core("sub", [left, two])
        else:
            far_over = m.go(-1, [zero, at, left, *others])
            m.here = here
            out[2] = self.core("sub", [left, two])
            out = m.enter([x for x in [far_over, m.go(-1, out)] if x >= 0], [T_I64, T_I64, T_I64, *types], 3 + len(types))
        self.env[a], self.env[a + 1], self.env[a + 2] = out[0], out[1], out[2]
        for k in range(len(some)):
            self.env[some[k][0]] = out[3 + k]
        self.dirty |= 99 << a  # (the five that it writes)

    def unless_so(self, c: int, ways: list[int]) -> None:
        """Goes on where c is not so; the way where it is goes to `ways`."""
        no: list[int] = []
        so, on = self.b.branch(c, -1, no, -1, no)
        ways.append(so)
        self.b.enter([on] if on >= 0 else no, no, 0)

    def no_object(self, x: int) -> int:
        """Whether an Any's word is no object's: None, a truth value, a number."""
        m = self.b
        return self.core("not under", [self.core("add", [x, m.number(T_I64, -8)]), m.number(T_I64, 0xFFFFFFFFFFF8)])

    def checks(self, pc: int, gives: int) -> int:
        """Whether an instruction is taken with the types of its operands; what it gives, which is `gives` or closer."""
        op, _, b, c = self.parts(pc)
        if op == IS:  # (of two objects of which nothing is known, both may be types: the VM compares what is in them)
            self.words(b, c)
        elif op == DYN:
            if self.f.code[pc + 1] & 255 != D_LEN:
                raise Refused("a dynamic operation")
            if self.k.all[self.get(b)][0] != im.LIST and self.get(b) != K_ANY:
                raise Refused("the length of an Any")
            return K_SMALL
        elif op == DYN2:
            if not (self.dynamic_op(pc) == D_ITEM and self.any_list(b) and self.get(c) <= K_INT):
                if not self.numbers(self.get(b), self.get(c)) or not D_EQ <= self.dynamic_op(pc) <= D_GE and gives == K_ANY:
                    raise Refused("a dynamic operation on what is no number")
        elif self.get(b) == K_ANY or gives != self.get(b) and not (gives <= K_INT and self.get(b) <= K_INT):
            raise Refused("an Any as another type")
        return gives

    def gives_of(self, f: Func) -> int:
        """The type of what a call gives."""
        return self.k.of(self.flow.given_by(f.name)) if f.name in self.image.functions else self.k.at(f.result)

    def is_tuple(self, t: int) -> bool:
        """A tuple of numbers, strs and objects of classes, whose items an Any has as Anys."""
        of = self.k.all[t] if t >= 0 else [-1]
        return of[0] == im.TUPLE and len(of) > 1 and all([self.image.types[x][0] in [im.INT, im.FLOAT, im.BOOL, im.STR, im.CLASS] for x in of[1:]])

    def boxed_tuple(self, x: int, t: int) -> int:
        """The Any of a tuple."""
        n = self.image.types.index(self.k.all[t])
        return self.runtime(f"vm {Q_BOX}", [x, self.b.number(T_I64, n), self.place(FUNCTION + ITSELF)], [T_PTR, T_I64, T_PTR], [T_I64], ["writes(vm)"])

    def value_form(self, pc: int) -> list[int]:
        """The types that the function value takes which was met at a CALLF, and what it gives."""
        if pc not in self.seen_words or self.seen_words[pc] < 6:
            raise Refused("a function value")
        n = self.seen_words[pc]
        out: list[int] = []
        while n > 1:
            out.append([K_INT, K_FLOAT, K_BOOL, K_NONE, K_ANY, K_OBJECT][n % 6])
            n //= 6
        out.reverse()
        _, a, b, _ = self.parts(pc)
        if len(out) != b + 1 or K_NONE in out[:-1]:
            raise Refused("a function value of another form")
        for i in range(b):
            have = self.get(a + 1 + i)
            if out[i] <= K_BOOL and (have != out[i] and not (have <= K_INT and out[i] <= K_INT)) or out[i] == K_OBJECT and have != K_NONE and self.mir(have) != self.k.ref:
                raise Refused("a function value of another form")
        return out

    def by_any(self, pc: int) -> int:
        """The type of what an instruction gives that is done for an Any by its type, or by the VM (any_op); UNSET: it is another."""
        op, a, b, c = self.parts(pc)
        if op == DYNTO:
            if self.get(b) != K_ANY and self.k.mir[self.get(b)] != self.k.ref:
                return UNSET
            t = self.k.at(self.f.code[pc + 1])
            tag = self.k.all[t][0]
            if t == K_ANY and self.get(b) == K_ANY and self.image.types[self.f.code[pc + 1]][0] in [18, 21]:
                return K_ANY
            if self.get(b) != K_ANY and (t <= K_BOOL or tag != im.CLASS and not (tag == im.OPT and self.image.types[self.k.all[t][1]][0] == im.CLASS) or self.k.mir[t] != self.k.ref):
                return UNSET
            if t <= K_BOOL or tag in [im.CLASS, im.STR] or tag == im.OPT and self.image.types[self.k.all[t][1]][0] in [im.CLASS, im.STR]:
                return t
            return UNSET
        if op == BOX and c == 0 and self.is_tuple(self.get(b)) and self.get(b) == self.k.at(self.f.code[pc + 1]):
            return self.get(b)  # (made an Any where one is wanted: most often the next is made this again)
        if op == BOX and self.type_in(pc) not in [im.INT, im.FLOAT, im.BOOL]:
            return K_ANY if self.get(b) > K_FLOAT and self.get(b) != K_ANY else UNSET
        if op == ANYIS:
            if self.told(pc) >= 0:
                return K_BOOL
            return K_BOOL if (self.get(b) == K_ANY or self.k.mir[self.get(b)] == self.k.ref) and (c & 1 or self.type_in(pc) not in [im.FLOAT, im.INT, im.BOOL, im.NONE]) else UNSET
        if op != DYN and op != DYN2:
            return UNSET
        what = self.f.code[pc + 1] & 255
        if op == DYN and what == D_BUILTIN and self.image.constants[(self.f.code[pc + 1] >> 8) - 1] == "unbound":
            return K_ANY
        if op == DYN and what == D_BUILTIN and c == 1 and self.image.constants[(self.f.code[pc + 1] >> 8) - 1] == "real" and self.get(b) in [K_SMALL, K_FLOAT]:
            return K_FLOAT
        first, second = self.get(b) if op == DYN2 or c else K_NONE, self.get(c if op == DYN2 else b + 1) if op == DYN2 or c > 1 else K_NONE
        if op == DYN and what == D_MINUS and first in [K_SMALL, K_FLOAT]:
            return first
        if op == DYN2 and self.operates(pc):
            return K_ANY if second <= K_ANY or self.k.mir[second] == self.k.ref else UNSET
        if first <= K_FLOAT and second <= K_FLOAT:
            if op == DYN2 and what == D_POW and K_INT not in [first, second] and K_FLOAT in [first, second]:
                return K_FLOAT
            if op == DYN2 and self.bits_of(what) and first == K_SMALL and second == K_SMALL:
                return K_SMALL
            if op != DYN2 or what not in OF_VM:
                return UNSET
        if op == DYN and what == D_BUILTIN:
            name = self.image.constants[(self.f.code[pc + 1] >> 8) - 1]
            if name == "exact" and first <= K_INT and self.f.code[pc - 1] & 255 == LOADK and self.image.constants[self.f.code[pc - 1] >> 16] == "int":
                return first
            if c == 2 and (name == "method_there" or name == "exact") and first == K_ANY:
                return K_ANY
            # (the VM does others whose result is known to be an Any's word, or a bool)
            if str(name) not in BUILTINS and str(name) not in ["set", "tuple_of", "type", "omitted", "notimplemented", "union", "kwargs*", "kwargs*1", "isinstance_builtin", "real"]:
                return UNSET
            for i in range(c):
                have = self.regs[b + i]
                if have == UNSET or have == K_CLASH or have > K_ANY and self.k.mir[have] != self.k.ref:
                    return UNSET
            return K_BOOL if name == "isinstance_builtin" else K_ANY
        if op == DYN and (what == D_METHOD or what == D_CALL and self.f.code[pc + 1] >> 8 == 0):
            if first != K_ANY and self.k.mir[first] != self.k.ref or c > 5:
                return UNSET
            for i in range(1, c):
                have = self.get(b + i)
                if have > K_ANY and self.k.mir[have] != self.k.ref:
                    return UNSET
            return K_ANY
        if op == DYN and what == D_UNPACK:
            return K_ANY if first == K_ANY and self.header == 16 and self.parts_of(pc) > 0 else UNSET
        if what == D_GETATTR or what == D_SETATTR:
            return K_ANY if first == K_ANY or self.k.mir[first] == self.k.ref else UNSET
        if what in [D_IS, D_ISNOT]:
            return K_BOOL
        if op == DYN and what == D_SETITEM and c == 3:
            return K_ANY
        if op == DYN and what == D_TRUTH:
            return K_BOOL
        if what in OF_VM:  # (whatever it asks of the program: the VM runs it)
            for r in [b, c] if op == DYN2 else [b + i for i in range(c)]:
                have = self.regs[r]
                if have == UNSET or have == K_CLASH or have > K_ANY and self.k.mir[have] != self.k.ref:
                    return UNSET
            return K_BOOL if what in [D_IN, D_NOTIN] else K_INT if what == D_INT else K_FLOAT if what == D_FLOAT else K_ANY
        if what >= D_IADD:
            what -= D_IADD
        if self.f.code[pc + 1] >> 8 or not (what <= D_MOD and what != 3 or D_EQ <= what <= D_GE or what == D_ITEM):
            return UNSET
        if what == D_ITEM and self.any_list(b) and self.get(c) <= K_INT and not self.general:
            return UNSET
        if what != D_ITEM and first <= K_FLOAT and second <= K_FLOAT:
            return UNSET
        if not self.general:
            self.wants_general = True
            return UNSET
        return K_BOOL if D_EQ <= what <= D_GE else K_ANY

    def operates(self, pc: int) -> bool:
        """Whether an operation is asked of an object of the program's, whose class may have a method for it: a - b, a(b)."""
        op, _, b, _ = self.parts(pc)
        w = self.f.code[pc + 1]
        name = operator(w) if op == DYN2 else "__call__" if op == DYN and w == D_CALL else ""
        return name != "" and self.get(b) > K_ANY and self.header == 16 and self.inliner.answers(self.k.all[self.get(b)], name)

    def is_below(self, t: list[int], of: list[int]) -> bool:
        """Whether an object of type t is always one of type `of`, a class or that or None."""
        if of[0] == im.OPT:
            of = self.image.types[of[1]]
            if t[0] == im.OPT:
                t = self.image.types[t[1]]
        if t[0] != im.CLASS or of[0] != im.CLASS or max(t[1], of[1]) >= len(self.image.classrefs):
            return False
        name, top = self.image.classrefs[t[1]], self.image.classrefs[of[1]]
        for _ in range(100):
            if name == top:
                return True
            if name not in self.image.classes:
                return False
            name = self.image.classes[name].base
        return False

    def told(self, pc: int) -> int:
        """ANYIS of a number or of None, which its type here answers: 0 or 1; -1: it does not."""
        t = self.get(self.f.code[pc] >> 16 & 255)
        if t > K_NONE:
            return -1
        tag = im.CLASS if self.f.code[pc] >> 24 & 1 else self.type_in(pc)
        if tag not in [im.INT, im.FLOAT, im.BOOL, im.NONE, im.STR, im.CLASS, im.LIST, im.DICT]:
            return -1
        own = im.INT if t <= K_INT else im.FLOAT if t == K_FLOAT else im.BOOL if t == K_BOOL else im.NONE
        return 1 if tag == own or tag == im.INT and own == im.BOOL else 0

    def any_op(self, pc: int) -> None:
        """What by_any says: in the code where the type is the one that was met, else the VM does it, or it is left before."""
        op, a, b, c = self.parts(pc)
        what = self.f.code[pc + 1] & 255 if op == DYN or op == DYN2 else -1  # (what follows the others is a type)
        gives = self.by_any(pc)
        if self.any_at_once(pc, gives):
            return
        there = op == DYN and what == D_BUILTIN and self.image.constants[(self.f.code[pc + 1] >> 8) - 1] == "method_there"
        slow: list[int] = []
        ways: list[int] = []
        exact = -1  # the way with a number as the field has it
        types = [] if gives == K_NONE else [self.passed(gives)]
        self.fails()  # (with what the registers hold before)
        x = self.as_word(b) if (op != DYN or c) and self.get(b) > K_BOOL else -1
        if op == DYNTO and gives == K_BOOL:
            self.any_to_bool(x, slow, ways)
        elif op == DYNTO and gives <= K_INT or op == DYNTO and gives == K_FLOAT:
            self.any_to_number(x, gives, slow, ways)
        elif op == ANYIS:
            self.any_is_instance(pc, x, slow, ways)
        elif what in [D_IS, D_ISNOT] and self.get(c if op == DYN2 else b + 1) > K_BOOL and x >= 0:
            self.any_is(pc, x, slow, ways)
        elif op == DYN and what == D_TRUTH and x >= 0:
            self.any_truth(x, slow, ways)
        elif what == D_ITEM and op == DYN2 or what == D_SETITEM and op == DYN:
            self.any_item(pc, x, slow, ways)
        elif op == DYN and what == D_ITER and c == 1 and x >= 0 and self.header == 16:
            ways += self.iterates(x, slow)
        elif op == DYN and what == D_BUILTIN and (self.image.constants[(self.f.code[pc + 1] >> 8) - 1] == "tuple_of" and c == 1 and x >= 0 or self.image.constants[(self.f.code[pc + 1] >> 8) - 1] == "set" and c == 0):
            self.any_new_of(x, slow, ways)
        elif op == DYN and what == D_BUILTIN and x >= 0 and self.image.constants[(self.f.code[pc + 1] >> 8) - 1] == "real":
            self.any_real(x, slow, ways)
        elif op == DYN and what == D_BUILTIN and x >= 0 and self.image.constants[(self.f.code[pc + 1] >> 8) - 1] == "union":
            self.any_union(pc, x, slow, ways)
        elif op == DYN2 and D_EQ <= what <= D_GE and all([self.get(q) in [K_ANY, K_SMALL, K_INT] for q in [b, c]]):
            self.any_compare(pc, slow, ways)
        elif x >= 0 and (op == DYNTO and gives > K_BOOL or there or op == DYN and what in [D_GETATTR, D_SETATTR]):
            exact = self.any_field(pc, x, there, slow, ways)
        self.any_end(pc, gives, exact, types, slow, ways)

    def any_at_once(self, pc: int, gives: int) -> bool:
        """What of an instruction for an Any needs no test of the word, or no way of its own; False: it is none of these."""
        m = self.b
        op, a, b, c = self.parts(pc)
        what = self.f.code[pc + 1] & 255 if op == DYN or op == DYN2 else -1
        if op == DYN and what == D_BUILTIN:
            name = self.image.constants[(self.f.code[pc + 1] >> 8) - 1]
            if name == "unbound":
                self.env[a] = m.number(T_I64, UNBOUND)
                return True
            if name == "omitted" and c == 0:
                self.env[a] = self.core("word of", [self.need(OMITTED, 0)])
                return True
            if name == "exact" and gives <= K_INT:
                self.env[a] = self.have(b)
                return True
            if name == "real" and gives == K_FLOAT:
                self.env[a] = self.number(self.get(b), self.have(b), False)
                return True
        if op == DYN and what in [D_METHOD, D_CALL] or op == DYN2 and (self.operates(pc) or self.get(b) == K_ANY and len(self.inliner.having(operator(what))) > 0):
            self.call_any(pc)
            return True
        if op == DYN and what == D_UNPACK:
            self.unpack(pc)
            return True
        if op == BOX:
            of = self.image.types[self.f.code[pc + 1]]
            of = self.image.types[of[1]] if of[0] == im.OPT else of
            if of[0] == im.TYPE and self.get(b) > K_BOOL and self.type_as_any(b) >= 0:
                self.env[a] = self.core("word of", [self.type_as_any(b)])
                return True
            if of[0] in [im.CLASS, im.STR] and (self.get(b) == K_NONE or self.k.mir[self.get(b)] == self.k.ref):
                self.env[a] = self.as_word(b)  # (an object's word is what an Any of it is)
                return True
            self.do(pc)
            self.dirty |= 1 << a
            self.env[a] = self.core("load word in vm", [self.offset(self.file, 8 * a)])
            return True
        if op == DYNTO and self.get(b) > K_ANY and self.is_below(self.k.all[self.get(b)], self.k.all[gives]):
            self.env[a] = self.have(b)
            return True
        if op == ANYIS and self.told(pc) >= 0:
            self.env[a] = m.number(T_I8, self.told(pc))
            return True
        if op == DYN2 and gives == K_SMALL and self.bits_of(what):  # (small ints as they are: twice their value)
            self.env[a] = self.core(self.bits_of(what), [self.have(b), self.have(c)])
            return True
        if op == DYN2 and gives == K_FLOAT and what == D_POW:
            self.fails()
            which, given = self.power(self.number(self.get(b), self.have(b), False), self.number(self.get(c), self.have(c), False))
            out = self.runtime(f"vm {which}", given, [T_F64] * len(given), [T_F64, T_I64], [])
            self.guard(self.core("none of", [out + 1, m.number(T_I64, 0)]))
            self.env[a] = out
            return True
        if op == DYN and what == D_MINUS and gives in [K_SMALL, K_FLOAT]:
            if gives == K_FLOAT:
                self.env[a] = self.core("fneg", [self.have(b)])
                return True
            self.fails()
            self.env[a] = self.tested("py::int::try_short", [self.tried("py::int::sub", [m.number(T_I64, 0), self.have(b)], True)])[0]
            return True
        if op == DYN and what == D_INT and self.get(b) == K_FLOAT:
            self.env[a] = self.quickly(pc, Q_TO_INT, [self.have(b)], K_INT)
            return True
        if op == DYN and what == D_TRUTH and self.get(b) <= K_NONE:  # (a number, or None, that is known as one)
            t = self.get(b)
            self.env[a] = m.number(T_I8, 0) if t == K_NONE else self.have(b) if t == K_BOOL else self.core("fcmp ne", [self.have(b), m.real(T_F64, 0.0)]) if t == K_FLOAT else self.core("set", [self.have(b), m.number(T_I64, 0)])
            return True
        return False

    def any_to_bool(self, x: int, slow: list[int], ways: list[int]) -> None:
        """bool(x) where x is True or False."""
        m = self.b
        no: list[int] = []
        left, on = m.branch(self.core("is set", [self.core("and", [x, m.number(T_I64, -2)]), m.number(T_I64, 6)]), -1, no, -1, no)
        slow.append(left)
        m.enter([on], no, 0)
        ways.append(m.go(-1, [self.core("none of", [x, m.number(T_I64, 7)])]))

    def any_to_number(self, x: int, gives: int, slow: list[int], ways: list[int]) -> None:
        """An int or a float out of an Any."""
        m = self.b
        no: list[int] = []
        y, far = self.op("py::any::try_float" if gives == K_FLOAT else "py::any::try_int", [x])
        left, on = m.branch(far, -1, no, -1, no)
        slow.append(left)
        m.enter([on], no, 0)
        ways.append(m.go(-1, [y]))

    def any_is_instance(self, pc: int, x: int, slow: list[int], ways: list[int]) -> None:
        """isinstance() of an Any, by the type that the cell has."""
        m = self.b
        no: list[int] = []
        left, on = m.branch(self.no_object(x), -1, [m.number(T_I8, 0)], -1, no)
        ways.append(left)
        m.enter([on], no, 0)
        cell = self.core("load word", [self.place(CELL + pc)])
        left, on = m.branch(self.core("is set", [self.core("shl", [self.core("xor", [self.core("load word", [x]), cell]), m.number(T_I64, 16)]), m.number(T_I64, 0)]), -1, no, -1, no)
        slow.append(left)
        m.enter([on], no, 0)
        ways.append(m.go(-1, [self.core("set", [self.core("lshr", [cell, m.number(T_I64, 48)]), m.number(T_I64, 0)])]))

    def any_is(self, pc: int, x: int, slow: list[int], ways: list[int]) -> None:
        """`is` and `is not`, with an operand that is a word."""
        m = self.b
        op, a, b, c = self.parts(pc)
        what = self.f.code[pc + 1] & 255 if op == DYN or op == DYN2 else -1
        no: list[int] = []
        # (None is itself alone; so is an object of a class of the program's, as whose type the cell has it)
        y = self.as_word(c if op == DYN2 else b + 1)
        same = self.core("none of" if what == D_IS else "is set", [x, y])
        for w in [x, y]:
            left, on = m.branch(self.core("none of", [w, m.number(T_I64, 0)]), -1, [same], -1, no)
            ways.append(left)
            m.enter([on] if on >= 0 else no, no, 0)
        left, on = m.branch(self.no_object(x), -1, no, -1, no)
        slow.append(left)
        m.enter([on] if on >= 0 else no, no, 0)
        far, on = m.branch(self.core("none of", [x, y]), -1, [m.number(T_I8, 1 if what == D_IS else 0)], -1, no)  # (one object is itself, whatever it is)
        ways.append(far)
        m.enter([on] if on >= 0 else no, no, 0)
        self.known_class(pc, x, slow)
        ways.append(m.go(-1, [same]))

    def any_truth(self, x: int, slow: list[int], ways: list[int]) -> None:
        """The truth of an Any that is None or a bool."""
        m = self.b
        no: list[int] = []
        left, on = m.branch(self.core("none of", [x, m.number(T_I64, 0)]), -1, [m.number(T_I8, 0)], -1, no)
        ways.append(left)
        m.enter([on] if on >= 0 else no, no, 0)
        left, on = m.branch(self.core("is set", [self.core("and", [x, m.number(T_I64, -2)]), m.number(T_I64, 6)]), -1, no, -1, no)
        slow.append(left)
        m.enter([on] if on >= 0 else no, no, 0)
        ways.append(m.go(-1, [self.core("none of", [x, m.number(T_I64, 7)])]))

    def any_item(self, pc: int, x: int, slow: list[int], ways: list[int]) -> None:
        """x[i] and x[i] = y of a list of Anys (x[i] of a tuple too) by an int."""
        m = self.b
        op, a, b, c = self.parts(pc)
        what = self.f.code[pc + 1] & 255 if op == DYN or op == DYN2 else -1
        no: list[int] = []
        i = c if op == DYN2 else b + 1
        if x >= 0 and self.get(b) != K_STR and self.get(i) in [K_SMALL, K_INT, K_ANY]:  # (a list of Anys, and an int in its bounds)
            left, on = m.branch(self.no_object(x), -1, no, -1, no)
            slow.append(left)
            m.enter([on] if on >= 0 else no, no, 0)
            index = self.have(i)
            if self.get(i) == K_ANY:
                index, far = self.op("py::any::try_int", [index])
                left, on = m.branch(far, -1, no, -1, no)
                slow.append(left)
                m.enter([on] if on >= 0 else no, no, 0)
            if self.get(i) == K_INT:
                left, on = m.branch(self.core("set", [self.core("and", [index, m.number(T_I64, 1)]), m.number(T_I64, 0)]), -1, no, -1, no)
                slow.append(left)
                m.enter([on] if on >= 0 else no, no, 0)
            held = self.core("load word", [x])
            other, on = m.branch(self.core("is set", [held, self.core("load word in fixed", [self.place(WORDS)])]), -1, no, -1, no)
            if what == D_ITEM and self.header == 16:  # (or a tuple of them)
                m.enter([other] if other >= 0 else no, no, 0)
                other, same = m.branch(self.core("is set", [held, self.core("word of", [self.need(TUPLE_TYPE, 0)])]), -1, no, -1, no)
                m.enter([same] if same >= 0 else no, no, 0)
                # (its number of items, and how they are traced; of one that is an Any all are Anys)
                head, k = self.core("load word in fixed", [self.offset(x, 8)]), self.core("lshr", [index, m.number(T_I64, 1)])
                left, same = m.branch(self.core("not under", [k, self.core("and", [head, m.number(T_I64, 0xFFFFFFFF)])]), -1, no, -1, no)
                slow.append(left)
                m.enter([same] if same >= 0 else no, no, 0)
                ways.append(m.go(-1, [self.core("load word in fixed", [self.offset(self.core("ptradd", [x, self.core("shl", [k, m.number(T_I64, 3)])]), 16)])]))
            slow.append(other)
            m.enter([on] if on >= 0 else no, no, 0)
            k = index
            left, on = m.branch(self.core("not under", [k, self.op("py::list::len", [x])[0]]), -1, no, -1, no)
            slow.append(left)
            m.enter([on] if on >= 0 else no, no, 0)
            k = self.core("lshr", [k, m.number(T_I64, 1)])
            if what == D_ITEM:
                ways.append(m.go(-1, [self.op("py::list::get<any>", [x, k])[0]]))
            else:
                y = self.stored(b + 2, K_ANY)
                self.op("py::list::set<any>", [x, k, y])
                self.shade(b + 2, y)
                ways.append(m.go(-1, [m.number(T_I64, 0)]))

    def any_new_of(self, x: int, slow: list[int], ways: list[int]) -> None:
        """tuple_of() of a list of Anys, and an empty set."""
        m = self.b
        no: list[int] = []
        y = self.runtime(f"vm {Q_NEW_SET}", [], [], [T_I64], ["writes(vm)"]) if x < 0 else self.runtime(f"vm {Q_TUPLE_OF}", [x], [T_I64], [T_I64], ["writes(vm)"])
        left, on = m.branch(self.core("none of", [y, m.number(T_I64, 0)]), -1, no, -1, [y])
        slow.append(left)
        ways.append(on)

    def any_real(self, x: int, slow: list[int], ways: list[int]) -> None:
        """What a function of `math` is given: a float is itself."""
        m = self.b
        no: list[int] = []
        _, far = self.op("py::any::try_float", [x])
        left, on = m.branch(far, -1, no, -1, [x])
        slow.append(left)
        ways.append(on)

    def any_union(self, pc: int, x: int, slow: list[int], ways: list[int]) -> None:
        """A value that a union lets through."""
        m = self.b
        no: list[int] = []
        # (what passes is given as it is: an int or a None, if one did before, and an object of the type that did)
        passes = self.core("load word", [self.offset(self.place(CELL + pc), 8)])
        left, on = m.branch(self.no_object(x), -1, no, -1, no)
        m.enter([on] if on >= 0 else no, no, 0)
        far, same = m.branch(self.core("is set", [self.core("load word", [x]), self.core("load word", [self.place(CELL + pc)])]), -1, no, -1, [x])
        ways.append(same)
        slow.append(far)
        m.enter([left] if left >= 0 else no, no, 0)
        number, other = m.branch(self.core("above", [x, m.number(T_I64, 0xFFFFFFFFFFFF)]), -1, no, -1, no)
        for e, bit in [(number, 1), (other, 2)]:
            if e < 0:
                continue
            m.enter([e], no, 0)
            far, on = m.branch(self.core("none of", [x if bit == 2 else self.core("lshr", [x, m.number(T_I64, 48)]), m.number(T_I64, 0 if bit == 2 else 0xFFFF)]), -1, no, -1, no)
            slow.append(on)
            m.enter([far] if far >= 0 else no, no, 0)
            far, on = m.branch(self.core("none of", [self.core("and", [passes, m.number(T_I64, bit)]), m.number(T_I64, 0)]), -1, no, -1, [x])
            slow.append(far)
            ways.append(on)

    def any_compare(self, pc: int, slow: list[int], ways: list[int]) -> None:
        """A comparison of two Anys, or ints, that are small ints."""
        m = self.b
        op, _, b, c = self.parts(pc)
        what = self.f.code[pc + 1] & 255 if op == DYN or op == DYN2 else -1
        no: list[int] = []
        two: list[int] = []
        for q in [b, c]:
            if self.get(q) <= K_INT:
                if self.get(q) == K_INT:
                    left, on = m.branch(self.core("set", [self.core("and", [self.have(q), m.number(T_I64, 1)]), m.number(T_I64, 0)]), -1, no, -1, no)
                    slow.append(left)
                    m.enter([on] if on >= 0 else no, no, 0)
                two.append(self.have(q))
                continue
            y, far = self.op("py::any::try_int", [self.have(q)])
            left, on = m.branch(far, -1, no, -1, no)
            slow.append(left)
            m.enter([on] if on >= 0 else no, no, 0)
            two.append(y)
        ways.append(m.go(-1, [self.compared(what - D_EQ, two[0], two[1], False, True)]))

    def any_field(self, pc: int, x: int, there: bool, slow: list[int], ways: list[int]) -> int:
        """Of an object: as a class or a str, a method that is there, an attribute got or set.
        Gives the way with a number as the field has it; -1: there is none."""
        m = self.b
        op, a, b, _ = self.parts(pc)
        what = self.f.code[pc + 1] & 255 if op == DYN or op == DYN2 else -1
        no: list[int] = []
        exact = -1
        if op == DYNTO and self.type_in(pc) == im.OPT:
            left, on = m.branch(self.core("none of", [x, m.number(T_I64, 0)]), -1, [x], -1, no)
            ways.append(left)
            m.enter([on] if on >= 0 else no, no, 0)
        left, on = m.branch(self.no_object(x), -1, no, -1, no)
        slow.append(left)
        m.enter([on], no, 0)
        if op == DYN and what == D_SETATTR and (self.get(b + 1) == K_ANY or self.get(b + 1) == K_NONE or self.k.mir[self.get(b + 1)] == self.k.ref):
            ways.append(self.sets_object(pc, x, b + 1))
        cell = self.known_class(pc, x, slow, 4 if op == DYNTO or there or what == D_GETATTR else 2, op == DYN and what == D_GETATTR)
        if op == DYNTO or there:
            ways.append(m.go(-1, [x]))
        else:
            # (the field's place, 13 bits, and what it holds: an Any, an int, a bool or a float)
            cell = self.core("lshr", [cell, m.number(T_I64, 48)])
            at = self.core("ptradd", [x, self.core("mul", [self.core("and", [cell, m.number(T_I64, 0x1FFF)]), m.number(T_I64, 8)])])
            holds = self.core("lshr", [cell, m.number(T_I64, 13)])
            t = self.regs_after[a] if what == D_GETATTR else self.get(b + 1)
            own = 1 if t == K_SMALL or t == K_INT else 2 if t == K_BOOL else 3 if t == K_FLOAT else 0
            left, on = m.branch(self.core("is set", [holds, m.number(T_I64, own)]), -1, no, -1, no)
            if what == D_GETATTR and left >= 0:
                m.enter([left], no, 0)
                left, any_ = m.branch(self.core("is set", [holds, m.number(T_I64, 0 if own else 2)]), -1, no, -1, no)
                m.enter([any_] if any_ >= 0 else no, no, 0)
                y = self.core("load word", [at])
                ways.append(m.go(-1, [y if own else self.core("add", [self.core("lshr", [y, m.number(T_I64, 1)]), m.number(T_I64, 6)])]))
            elif own and left >= 0:  # (a number in a field for Anys)
                m.enter([left], no, 0)
                left, any_ = m.branch(self.core("is set", [holds, m.number(T_I64, 0)]), -1, no, -1, no)
                m.enter([any_] if any_ >= 0 else no, no, 0)
                y = self.stored(b + 1, K_ANY)
                self.core("store word", [y, at])
                self.shade(b + 1, y)
                ways.append(m.go(-1, [m.number(T_I64, 0)]))
            slow.append(left)
            m.enter([on] if on >= 0 else no, no, 0)
            if what == D_GETATTR and own:
                direct = self.core("load float" if t == K_FLOAT else "load word", [at])
                if t == K_SMALL:
                    self.tested("py::int::large", [direct])
                exact = m.go(-1, [direct])
            elif what == D_GETATTR:
                ways.append(m.go(-1, [self.core("load word", [at])]))
            else:
                y = self.stored(b + 1, K_ANY if own == 0 else t)
                if t == K_BOOL:
                    y = self.core("select", [y, m.number(T_I64, 2), m.number(T_I64, 0)])
                self.core("store float" if t == K_FLOAT else "store word", [y, at])
                self.shade(b + 1, y)
                ways.append(m.go(-1, [m.number(T_I64, 0)]))
        return exact

    def any_end(self, pc: int, gives: int, exact: int, types: list[int], slow: list[int], ways: list[int]) -> None:
        """The way by the VM (`slow`), where the ways meet, and what the instruction gives."""
        m = self.b
        op, a, _, _ = self.parts(pc)
        what = self.f.code[pc + 1] & 255 if op == DYN or op == DYN2 else -1
        no: list[int] = []
        if slow or not ways:
            if slow:
                m.enter(slow, no, 0)
            self.dynamic_slow(pc)
            at = self.offset(self.file, 8 * a)
            if gives == K_FLOAT:
                y = self.core("load float in vm", [at])
            else:
                y = self.core("load word in vm", [at])
                if gives == K_BOOL:
                    y = self.core("set", [y, m.number(T_I64, 0)])
            ways.append(m.go(-1, [y]))
        out = m.enter([e for e in ways if e >= 0], types, 1)[0]
        if gives == K_ANY and what != D_SETATTR and what != D_SETITEM:
            self.behind(pc, a, out, len(self.env))
            out = self.recorded_as(pc, out, self.regs_after[a])
            if exact >= 0:
                out = m.enter([e for e in [exact, m.go(-1, [out])] if e >= 0], [self.passed(self.regs_after[a])], 1)[0]
        self.env[a] = out

    def bits_of(self, what: int) -> str:
        """The operation of &, | and ^, and of their like in place; "": another."""
        what -= D_IADD if what >= D_IADD else 0
        return ["and", "either", "xor"][what - 10] if 10 <= what <= 12 else ""

    def parts_of(self, pc: int) -> int:
        """How many values an assignment takes apart; 0: more than nine, or some go into a list."""
        name = str(self.image.constants[(self.f.code[pc + 1] >> 8) - 1])
        return int(name) if len(name) == 1 and name.isdigit() else 0

    def taken(self, pc: int, n: int) -> tuple[int, list[tuple[int, int]]]:
        """Where the values that were taken apart are all in their variables, and by value its instruction (TGET) and its variable. -1: somebody else
        reads the tuple, or something else is done between."""
        _, a, _, _ = self.parts(pc)
        none: list[tuple[int, int]] = []
        out: list[tuple[int, int]] = []
        gone = 1 << a
        at = self.at[pc]
        whole = a
        if self.is_start[at]:
            return -1, none
        if self.f.code[at] & 255 == MOV and self.f.code[at] >> 16 & 255 == a:
            whole = self.f.code[at] >> 8 & 255
            gone |= 1 << whole
            at = self.at[at]
        for k in range(n):
            if at >= len(self.at) or self.at[at] < 0 or self.is_start[at]:
                return -1, none
            op, r, b, c = self.parts(at)
            if op != TGET or b != whole or c != k or r == whole:
                return -1, none
            tget = at
            at = self.at[at]
            if at < len(self.at) and not self.is_start[at] and self.f.code[at] & 255 == MOV and self.f.code[at] >> 16 & 255 == r:
                gone |= 1 << r
                r = self.f.code[at] >> 8 & 255
                at = self.at[at]
            if gone >> r & 1:
                return -1, none
            out.append((tget, r))
        if at >= len(self.at) or self.live[at] & gone:
            return -1, none
        return at, out

    def unpack(self, pc: int) -> None:
        """An Any is taken apart (`a, b = x`). A tuple of so many Anys is read, and a list of them, with no tuple made; the VM does the rest, and has a tuple
        then. A guard on what the values are leaves where all are in their variables: nothing is taken twice from an iterator."""
        m = self.b
        no: list[int] = []
        slow: list[int] = []
        _, a, b, _ = self.parts(pc)
        n = self.parts_of(pc)
        end, into = self.taken(pc, n)
        apart = end >= 0
        self.fails()
        x = self.have(b)
        types = [T_I64] * (n if apart else 1)
        ways: list[int] = []
        left, on = m.branch(self.no_object(x), -1, no, -1, no)
        slow.append(left)
        m.enter([on] if on >= 0 else no, no, 0)
        held = self.core("load word in fixed", [x])
        other, same = m.branch(self.core("is set", [held, self.core("word of", [self.need(TUPLE_TYPE, 0)])]), -1, no, -1, no)
        m.enter([same] if same >= 0 else no, no, 0)
        # (how many it has: whatever it was made as, one that is an Any has Anys)
        far, on = m.branch(self.core("is set", [self.core("and", [self.core("load word in fixed", [self.offset(x, 8)]), m.number(T_I64, 0xFFFFFFFF)]), m.number(T_I64, n)]), -1, no, -1, no)
        slow.append(far)
        m.enter([on] if on >= 0 else no, no, 0)
        ways.append(m.go(-1, [self.core("load word in fixed", [self.offset(x, 16 + 8 * k)]) for k in range(n)] if apart else [x]))
        if apart:
            m.enter([other] if other >= 0 else no, no, 0)
            far, same = m.branch(self.core("is set", [held, self.core("load word in fixed", [self.place(WORDS)])]), -1, no, -1, no)
            slow.append(far)
            m.enter([same] if same >= 0 else no, no, 0)
            far, on = m.branch(self.core("is set", [self.core("load word in size", [self.offset(x, 16)]), m.number(T_I64, n)]), -1, no, -1, no)
            slow.append(far)
            m.enter([on] if on >= 0 else no, no, 0)
            ways.append(m.go(-1, [self.op("py::list::get<any>", [x, m.number(T_I64, k)])[0] for k in range(n)]))
        else:
            slow.append(other)
        m.enter([e for e in slow if e >= 0], no, 0)
        self.dynamic_slow(pc)
        y = self.core("load word in vm", [self.offset(self.file, 8 * a)])
        ways.append(m.go(-1, [self.core("load word in fixed", [self.offset(y, 16 + 8 * k)]) for k in range(n)] if apart else [y]))
        out = m.enter([e for e in ways if e >= 0], types, len(types))
        self.env[a] = out[0]
        if not apart:
            return
        # (the register of the tuple itself is read by these instructions alone, which have the values)
        self.apart_items = out
        self.apart_to = into[-1][0]
        self.apart_ways = {}
        for pc_k, _ in into:
            way = self.leaves(end, self.regs, True)
            for r in range(len(way.env)):
                if not self.live[end] >> r & 1:
                    way.env[r], way.kinds[r] = -1, UNSET
            for k in range(n):
                way.env[into[k][1]], way.kinds[into[k][1]] = out[k], K_ANY
            way.last = pc_k
            self.apart_ways[pc_k] = way

    def iterates(self, x: int, slow: list[int]) -> list[int]:
        """The ways with an iterator of the Any x: of a range or a list of Anys a new one (dynamic.inc, DynIter), of an iterator itself."""
        m = self.b
        no: list[int] = []
        zero = m.number(T_I64, 0)
        left, on = m.branch(self.no_object(x), -1, no, -1, no)
        slow.append(left)
        m.enter([on] if on >= 0 else no, no, 0)
        held = self.core("load word in fixed", [x])
        ways: list[int] = []
        made: list[int] = []
        other, on = m.branch(self.core("is set", [held, self.core("word of", [self.need(RANGE_TYPE, 0)])]), -1, no, -1, no)
        m.enter([on] if on >= 0 else no, no, 0)
        made.append(m.go(-1, [zero, *[self.core("load word in fixed", [self.offset(x, at)]) for at in [24, 32, 40]], m.number(T_I64, 4), self.core("word of", [self.need(RANGE_STEPS, 0)])]))
        m.enter([other] if other >= 0 else no, no, 0)
        other, on = m.branch(self.core("is set", [held, self.core("load word in fixed", [self.place(WORDS)])]), -1, no, -1, no)
        m.enter([on] if on >= 0 else no, no, 0)
        made.append(m.go(-1, [x, zero, zero, zero, zero, self.core("word of", [self.place(Q_ITERATOR)])]))
        m.enter([other] if other >= 0 else no, no, 0)
        left, on = m.branch(self.core("is set", [held, self.core("word of", [self.place(Q_ITERATOR)])]), -1, no, -1, [x])
        ways.append(on)
        slow.append(left)
        source, index, stop, step, kind, of = m.enter(made, [T_I64] * 6, 6)
        self.may_make(slow)
        p = self.cell(self.need(ITERATOR_ROOM, 0), 64, slow)
        self.put_made([of, source, zero, index, stop, step, kind, zero], p, 0)
        ways.append(m.go(-1, [self.core("word of", [p])]))
        return ways

    def dynamic_slow(self, pc: int) -> None:
        """The VM does a dynamic operation, with its result in its register."""
        m = self.b
        op, a, _, _ = self.parts(pc)
        what = self.f.code[pc + 1] & 255 if op == DYN or op == DYN2 else -1
        no: list[int] = []
        self.hand_over(pc)
        args = [*self.where(pc), self.place(CELL + pc)]
        if op == DYN and what in [D_SETATTR, D_SETITEM] or what in OF_VM:
            said = self.runtime(f"vm {DYN_CHANGES}", args, [T_PTR, T_PTR, T_PTR, T_PTR], [T_I64])
        else:
            said = self.runtime(f"vm {DYNAMIC}", args, [T_PTR, T_PTR, T_PTR, T_PTR], [T_I64], ["raises", "writes(vm)"])
        if op != DYNTO and op != ANYIS:  # (2: what may run code of the program, which the VM does apart)
            far, on = m.branch(self.core("none of", [said, m.number(T_I64, 2)]), -1, no, -1, no)
            m.enter([far] if far >= 0 else no, no, 0)
            more = self.asks_vm(pc, m.number(T_I64, 0))
            way = self.leaves(pc, self.regs, False)
            _, off = m.branch(self.core("none of", [more, m.number(T_I64, 2)]), way.block, no, -1, no)
            m.enter([off] if off >= 0 else no, no, 0)
            first = m.go(-1, [more])
            m.enter([on] if on >= 0 else no, no, 0)
            said = m.enter([e for e in [first, m.go(-1, [said])] if e >= 0], [T_I64], 1)[0]
        self.raises_if(pc, said)
        self.dirty |= 1 << a

    def length(self, pc: int) -> int:
        """len() of an Any: of a list of them, a tuple or a set in the code."""
        m = self.b
        _, a, b, _ = self.parts(pc)
        no: list[int] = []
        x = self.have(b)
        self.fails()
        slow: list[int] = []
        left, on = m.branch(self.no_object(x), -1, no, -1, no)
        slow.append(left)
        m.enter([on] if on >= 0 else no, no, 0)
        held = self.core("load word in fixed", [x])
        other, on = m.branch(self.core("is set", [held, self.core("load word in fixed", [self.place(WORDS)])]), -1, no, -1, no)
        m.enter([on] if on >= 0 else no, no, 0)
        ways = [m.go(-1, [self.op("py::list::len", [x])[0]])]
        if self.header == 16:
            for kind in [self.place(Q_SET), self.need(TUPLE_TYPE, 0)]:
                m.enter([other] if other >= 0 else no, no, 0)
                other, on = m.branch(self.core("is set", [held, self.core("word of", [kind])]), -1, no, -1, no)
                m.enter([on] if on >= 0 else no, no, 0)
                n = self.core("load word", [self.offset(x, 32)]) if len(ways) == 1 else self.core("and", [self.core("load word in fixed", [self.offset(x, 8)]), m.number(T_I64, 0xFFFFFFFF)])
                ways.append(m.go(-1, [self.core("shl", [n, m.number(T_I64, 1)])]))
        slow.append(other)
        m.enter([e for e in slow if e >= 0], no, 0)
        self.dynamic_slow(pc)
        ways.append(m.go(-1, [self.core("load word in vm", [self.offset(self.file, 8 * a)])]))
        return m.enter([e for e in ways if e >= 0], [T_I64], 1)[0]

    def power(self, x: int, y: int) -> tuple[int, list[int]]:
        """The function for x ** y, and what it is given. Of a constant 2 a product, where that is what pow() gives (int.hpp, squared)."""
        m = self.b
        y = m.find(y)
        if m.what[y] == FLOAT and m.num[y] == float_word(2.0):
            return Q_SQUARE, [x]
        return Q_POW, [x, y]

    def quickly(self, pc: int, which: int, floats: list[int], gives: int) -> int:
        """What a function gives for these floats, or where it has no answer the VM."""
        m = self.b
        a = self.f.code[pc] >> 8 & 255
        no: list[int] = []
        self.fails()
        out = self.runtime(f"vm {which}", floats, [T_F64] * len(floats), [self.passed(gives), T_I64], [])
        far, on = m.branch(self.core("none of", [out + 1, m.number(T_I64, 0)]), -1, no, -1, [out])
        m.enter([far] if far >= 0 else no, no, 0)
        if self.f.code[pc] & 255 == DYN:
            self.dynamic_slow(pc)
        else:
            self.do(pc)
        self.dirty |= 1 << a
        return m.enter([e for e in [on, m.go(-1, [self.load(a, gives)])] if e >= 0], [self.passed(gives)], 1)[0]

    def instance(self, pc: int) -> int:
        """ISINST: by the object's type, for those that were met here the answer is in the cell."""
        m = self.b
        _, a, b, _ = self.parts(pc)
        if self.get(b) == K_NONE:
            return m.number(T_I8, 0)
        no: list[int] = []
        slow: list[int] = []
        x = self.as_word(b)
        none, on = m.branch(self.core("none of", [x, m.number(T_I64, 0)]), -1, [m.number(T_I8, 0)], -1, no)
        ways = [none]
        m.enter([on] if on >= 0 else no, no, 0)
        # (of a class that few are below: by their types)
        some = self.inliner.made_below(self.f.code[pc + 1])
        if 0 < len(some) <= MOST_ASKED:
            t = self.core("load word", [x])
            for number in some:
                other, on = m.branch(self.core("is set", [t, self.core("word of", [self.need(MADE_TYPE, number)])]), -1, no, -1, [m.number(T_I8, 1)])
                ways.append(on)
                m.enter([other] if other >= 0 else no, no, 0)
        cell = self.known_class(pc, x, slow, 4)
        ways.append(m.go(-1, [self.core("set", [self.core("lshr", [cell, m.number(T_I64, 48)]), m.number(T_I64, 0)])]))
        m.enter([e for e in slow if e >= 0], no, 0)
        self.hand_over(pc)
        self.runtime(f"vm {DYNAMIC}", [*self.where(pc), self.place(CELL + pc)], [T_PTR, T_PTR, T_PTR, T_PTR], [T_I64], ["raises", "writes(vm)"])
        self.dirty |= 1 << a
        ways.append(m.go(-1, [self.load(a, K_BOOL)]))
        return m.enter([e for e in ways if e >= 0], [T_I8], 1)[0]

    def sets_object(self, pc: int, x: int, r: int) -> int:
        """The way with register r stored in a field that is declared for objects of a class, where one of the type that was met is stored in an
        object of the type that was met (or None, if it may be)."""
        m = self.b
        no: list[int] = []
        other: list[int] = []
        y = self.stored(r, K_ANY) if self.get(r) != K_NONE else m.number(T_I64, 0)
        cell = self.core("load word", [self.offset(self.place(CELL + pc), 16)])
        left, on = m.branch(self.core("is set", [self.core("shl", [self.core("xor", [self.core("load word", [x]), cell]), m.number(T_I64, 16)]), m.number(T_I64, 0)]), -1, no, -1, no)
        other.append(left)
        m.enter([on] if on >= 0 else no, no, 0)
        good: list[int] = []
        left, on = m.branch(self.no_object(y), -1, no, -1, no)
        if left >= 0:  # (None: the sign says that it may be)
            m.enter([left], no, 0)
            zero, far = m.branch(self.core("none of", [y, m.number(T_I64, 0)]), -1, no, -1, no)
            other.append(far)
            m.enter([zero] if zero >= 0 else no, no, 0)
            far, zero = m.branch(self.core("not below", [cell, m.number(T_I64, 0)]), -1, no, -1, no)
            other.append(far)
            good.append(zero)
        m.enter([on] if on >= 0 else no, no, 0)
        far, same = m.branch(self.core("is set", [self.core("load word", [y]), self.core("load word", [self.offset(self.place(CELL + pc), 24)])]), -1, no, -1, no)
        other.append(far)
        good.append(same)
        m.enter(good, no, 0)
        at = self.core("ptradd", [x, self.core("mul", [self.core("and", [self.core("lshr", [cell, m.number(T_I64, 48)]), m.number(T_I64, 0x1FFF)]), m.number(T_I64, 8)])])
        self.core("store word", [y, at])
        self.shade(r, y)
        out = m.go(-1, [m.number(T_I64, 0)])
        m.enter(other, no, 0)
        return out

    def known_class(self, pc: int, x: int, slow: list[int], ways: int = 2, marked: bool = False) -> int:
        """Goes on if the object's type is one of those (two, or four) that were met here first: what the cell has of it. `marked`: the third's and the
        fourth's words have the top bit set, or are none of these (mir_dyn, GetAttr)."""
        m = self.b
        no: list[int] = []
        found: list[int] = []
        t = self.core("load word", [x])
        for i in range(ways):
            cell = self.core("load word", [self.offset(self.place(CELL + pc), 8 * i)])
            if marked and i >= 2:
                cell = self.core("xor", [cell, m.number(T_I64, -(1 << 63))])
                other = self.core("and", [self.core("xor", [t, cell]), m.number(T_I64, -(1 << 63) | 0xFFFFFFFFFFFF)])
            else:
                other = self.core("shl", [self.core("xor", [t, cell]), m.number(T_I64, 16)])
            on, left = m.branch(self.core("none of", [other, m.number(T_I64, 0)]), -1, [cell], -1, no)
            found.append(on)
            if i == ways - 1:
                slow.append(left)
            else:
                m.enter([left] if left >= 0 else no, no, 0)
        return m.enter([e for e in found if e >= 0], [T_I64], 1)[0]

    def form(self, f: Func) -> list[int]:
        """The types of a function's parameters, by which its unit takes them, whoever calls."""
        if f.name not in self.forms:
            raise Refused(f"a call of {f.name}")
        out = self.forms[f.name]
        for t in [*out, self.k.at(f.result)]:
            if t == UNSET or t == K_CLASH or t != K_NONE and self.k.mir[t] < 0:
                raise Refused(f"a call of {f.name}, a type of which is not known")
        if K_NONE in out:
            raise Refused(f"a call of {f.name}, which takes None alone")
        return out

    def asks_eqt(self, pc: int) -> bool:
        """Whether it is an EQT that runs code of the program for some objects, which the VM sees when it is asked (mir_eqt)."""
        t = self.image.types[self.f.code[pc + 1] & 0x3FFFFFFF]
        if t[0] == im.OPT:
            t = self.image.types[t[1]]
        return t[0] in [im.CLASS, 13, 18, 21]

    def opens(self, pc: int) -> bool:
        """Whether it is an UNBOX of an Any to an object, which its type says."""
        _, _, b, c = self.parts(pc)
        return self.get(b) == K_ANY and (c & 1 == 1 or self.type_in(pc) in [im.LIST, im.STR])

    def called_by(self, pc: int) -> Func:
        """The function that a call names; of a method the one that the object's declared class has, whose like is called."""
        if self.f.code[pc] & 255 == CALL:
            return self.callee(pc)
        t = self.type_of(self.f.code[pc] >> 8 & 255)
        name = method_of(self.image, t, self.f.code[pc + 1])
        if name not in self.image.functions:
            raise Refused("a method that is not known")
        return self.image.functions[name]

    def form_number(self, f: Func) -> int:
        """How a unit takes its arguments and gives its result, as one number: two units with the same can stand for each other."""
        out = 1
        for t in [*self.form(f), self.k.at(f.result)]:
            kind = 0 if t <= K_INT else 1 if t == K_FLOAT else 2 if t == K_BOOL else 3 if t == K_NONE else 4 if t == K_ANY else 5
            if kind == 5 and self.k.mir[t] != self.k.ref:
                kind = 0  # (an Enum's member)
            out = out * 6 + kind
            if out >= 1 << 58:
                raise Refused("many arguments")
        return out

    def passed(self, t: int) -> int:
        """MIR's type of an argument or a result: a float, a truth value, or a word."""
        return T_F64 if t == K_FLOAT else T_I8 if t == K_BOOL else T_I64

    def fits(self, t: int, to: int) -> None:
        """DYNTO: a number that is one of a union's members, or what is wanted, stays as it is."""
        want = self.image.types[to]
        tag = im.INT if t <= K_INT else im.FLOAT if t == K_FLOAT else im.BOOL if t == K_BOOL else im.NONE if t == K_NONE else -1
        if want == [tag] or want == T_ANY and tag >= 0 or tag == im.NONE and want[0] == im.OPT:
            return
        if tag >= 0 and want[0] in [18, 21] and any([self.image.types[m] == [tag] for m in want[1:]]):
            return
        raise Refused("an Any as another type")

    def any_list(self, r: int) -> bool:
        """Whether what register r holds is taken for a list of Anys (which is then tested)."""
        return self.get(r) == K_ANY or self.type_of(r)[0] == im.LIST and self.type_of(r)[2] == 0

    def large(self, k: int) -> bool:
        """Whether a constant is an int that is an object."""
        x = self.image.constants[k]
        return k not in self.image.raw and isinstance(x, int) and not -(1 << 62) <= x < 1 << 62

    def truth_of(self, pc: int) -> int:
        """TRUTH: 1: by a list's length; 2: whether there is an object; 3: of a number; 4: of a str; 0: the VM asks."""
        t = self.image.types[self.f.code[pc + 1]]
        have = self.get(self.f.code[pc] >> 16 & 255)
        if t[0] in [im.INT, im.FLOAT, im.BOOL] and have <= K_BOOL:
            return 3
        if t[0] == im.STR and self.k.all[have][0] == im.STR:
            return 4
        if t[0] == im.OPT and self.image.types[t[1]][0] == im.CLASS or t[0] == im.CLASS:
            return 2
        return 1 if t[0] == im.LIST else 0

    def simple(self, t: int) -> bool:
        """The image's type t: an int, a float, a bool or a str, whose operations run no code of the program."""
        return 0 <= t < len(self.image.types) and self.image.types[t][0] in [im.INT, im.FLOAT, im.BOOL, im.STR]

    def wants_any(self, pc: int) -> bool:
        """As Front's, but refused where it cannot be told: the VM's registers hold the two in different ways."""
        t = self.read_as(self.at[pc], self.f.code[pc] >> 8 & 255, 4)
        if t == K_ANY or t == K_FLOAT:
            return t == K_ANY
        raise Refused("a constant of which it is not known whether it is an Any")

    def read_as(self, pc: int, r: int, steps: int) -> int:
        """What whoever reads register r first, from pc on, takes it for: K_ANY or K_FLOAT; K_NONE: nobody does; UNSET: that is not told. `steps`: so
        many branches are followed, both ways."""
        while pc < len(self.f.code):
            op, a, b, c = self.parts(pc)
            word = self.f.code[pc + 1] if self.at[pc] > pc + 1 else 0
            if op == JMP:
                if self.jump(pc) <= pc:
                    break
                pc = self.jump(pc)
                continue
            if self.masks[pc] >> r & 1:
                t = UNSET
                if op in FLOAT_READERS:
                    t = K_FLOAT
                elif op == CALLF:
                    t = self.k.at(-1) if pc not in self.seen_words else self.value_form(pc)[r - a - 1] if r > a else UNSET
                elif op in [DYN, DYN2, UNBOX, ANYIS, LSET, LAPPEND]:
                    t = K_ANY
                elif op == MOV:
                    t = self.declared(pc, a)
                    i = self.f.region(pc) if self.f.regions else -1
                    if i >= 0 and pc >= self.f.regions[i].end:  # (what a body gives)
                        t = self.k.at(self.f.regions[i].result)
                    if t == UNSET:  # (a temporary: whoever reads that)
                        return self.read_as(self.at[pc], a, steps)
                elif op == INTO:
                    t = self.k.at(self.f.regions[self.f.region(self.jump(pc))].params[r - a])
                elif op == CALL:
                    t = self.k.at(self.callee(pc).params[r - a])
                elif op == CALLV and r > a and self.known[pc] and self.known[pc][a] >= 0:
                    name = method_of(self.image, self.k.all[self.known[pc][a]], word)
                    t = self.k.at(self.image.functions[name].params[r - a]) if name in self.image.functions else UNSET
                elif op == RET:
                    t = self.result
                elif op in [SETF, SETFS] and c == r and a != r and self.known[pc]:
                    of = self.k.all[self.known[pc][a]] if self.known[pc][a] >= 0 else []
                    fields = self.flow.fields(of) if of else []
                    t = self.k.at(fields[b]) if b < len(fields) else UNSET
                elif op == SETG:
                    t = self.k.at(self.image.globals[self.f.code[pc] >> 16][1])
                elif op in [BOX, TOSTR, REPR]:
                    t = self.k.at(word)
                elif op == EQT:
                    t = self.k.at(word & 0x3FFFFFFF)
                elif op == NEWLIST:
                    t = K_FLOAT if word == 2 else K_ANY if word == 0 else UNSET
                elif op == CALLN and r >= a:
                    letter = passed(self.native(pc).params, r - a)
                    t = K_FLOAT if letter == "f" else K_ANY if letter == "a" else UNSET
                    if r == a + 1 and self.image.natives[word] == "list.fill" and self.known[pc] and self.known[pc][a] >= 0:
                        of = self.k.all[self.known[pc][a]]
                        t = [K_ANY, UNSET, K_FLOAT][of[2]] if of[0] == im.LIST and 0 <= of[2] <= 2 else UNSET
                return t if t == K_FLOAT or t == K_ANY else UNSET
            if op in LEAVES:
                return K_NONE
            if self.jump(pc) >= 0 and self.declared(pc, r) == UNSET and self.f.code[pc] & 255 != INTO and steps > 0:
                # (a temporary's: whoever reads it behind the branch, on either way)
                some = [t for t in [self.read_as(to, r, steps - 1) for to in self.ends(pc)] if t != K_NONE]
                return some[0] if some and all([t == some[0] for t in some]) else UNSET if some else K_NONE
            if self.jump(pc) >= 0 or self.writes(pc) == r or r in self.beside(pc):
                t = self.declared(pc, r)
                return t if t == K_FLOAT or t == K_ANY else K_NONE if t == UNSET and self.jump(pc) < 0 else UNSET
            pc = self.at[pc]
        return UNSET

    def reads_any(self, pc: int) -> bool:
        try:
            return self.wants_any(pc)
        except Refused:  # (nor is the constant translated)
            return False

    def declared(self, pc: int, r: int) -> int:
        """The type of the variable that a register is, or UNSET."""
        t = self.f.type_at(pc, r)
        return self.k.at(t) if t >= 0 else UNSET

    def helped(self, pc: int) -> None:
        """Refused, if an instruction that the VM does could run code of the program."""
        op, _, b, c = self.parts(pc)
        if op == NEW:
            n = self.f.code[pc] >> 16
            if self.image.classrefs[n] not in self.image.classes:
                raise Refused("a new object of a class that is not the image's")
        elif op == TOSTR or op == REPR or op == LIN:
            if not self.simple(self.f.code[pc + 1]):
                raise Refused("a text or a search that may ask an object")
        elif op == DGET or op == DSET or op == DIN:
            d = self.type_of(c if op == DIN else self.f.code[pc] >> 8 & 255 if op == DSET else b)
            # (of one that was just made the key's own type tells it)
            if d[0] != im.DICT or not self.simple(d[1]) and not (d[1] < 0 and self.get(c if op == DGET else b) in [K_SMALL, K_INT, K_STR]):
                raise Refused("a dict whose keys are objects")
        elif op == CALLN:
            name = self.image.natives[self.f.code[pc + 1]]
            if self.native(pc).effects is None and not no_code(name) and not may_call(name):
                raise Refused(f"the native {name}")

    def plain_class(self, r: int) -> bool:
        """Whether the fields of the object in register r start where most objects' do: not an exception's or a host class's."""
        t = self.type_of(r)
        if t[0] == im.TUPLE and self.header:
            return True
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

    def met(self, pc: int, regs: list[int]) -> str:
        """An instruction with the types of what it reads."""
        some = self.masks[pc]
        return ",".join([str(pc)] + [str(regs[r]) for r in range(self.f.nregs) if some >> r & 1])

    def stops(self, pc: int) -> bool:
        return self.stop[pc] != "" and self.met(pc, self.regs) in self.stopped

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
            was = self.regs
            for pc in pcs:
                self.pc = pc
                if self.stops(pc):
                    gone = True
                    break
                was = list(self.regs)
                try:
                    self.step(pc)
                except Refused as e:
                    self.stop[pc] = str(e)
                    self.stopped[self.met(pc, was)] = True
                    gone = True
                    break
            if gone:
                continue
            after = self.resumed(pcs[-1]) if self.suspends(pcs[-1]) else self.regs
            bodies = self.bodies(pcs[-1])
            for to in self.ends(pcs[-1]):
                if self.body[to]:
                    there = self.for_case(to, was) if to in bodies else after
                    if not there:
                        continue
                    k = self.reach(to, there)
                    if k >= 0:
                        todo.append((to, k))

    def for_case(self, to: int, regs: list[int]) -> list[int]:
        """What the registers hold where the body for the objects of one class begins; []: it takes an argument as something else."""
        into = self.f.regions[self.f.region(to)]
        out = list(regs)
        for i in range(len(into.operands)):
            out[into.shift + i] = regs[into.operands[i]]
        for i in range(len(into.params)):
            r = into.shift + i
            if into.boxed and i:  # (dynamic code's call: what the function takes has to be what is there, or an Any)
                want, have = self.k.at(into.params[i]), out[r]
                if want == K_ANY and self.image.types[into.params[i]] == T_ANY and (have <= K_ANY and have not in [UNSET, K_CLASH] or have >= 0 and self.k.mir[have] == self.k.ref):
                    out[r] = K_ANY
                elif not (want <= K_INT and have <= K_INT or want == have and want in [K_FLOAT, K_BOOL] or have > K_ANY and self.is_below(self.k.all[have], self.k.all[want])) or have in [UNSET, K_CLASH]:
                    return []
                continue
            if into.params[i] >= 0 and (i == 0 or out[r] == K_OBJECT and self.k.mir[self.k.at(into.params[i])] == self.k.ref):
                out[r] = self.k.at(into.params[i])
        return out

    # ---- generators

    def suspends(self, pc: int) -> bool:
        return self.gen and self.f.code[pc] & 255 in [GEN, YIELD]

    def resumed(self, pc: int) -> list[int]:
        """What the registers hold behind a yield at `pc`, before which they held what they do now: the generator has them, as the VM's
        registers are. That they still hold the same numbers is tested."""
        op, _, b, c = self.parts(pc)
        now = self.at[pc]
        out = [UNSET] * self.f.nregs
        for r in range(self.f.nregs):
            if self.live[now] >> r & 1:
                t, have = self.known[now][r], self.regs[r] if op == YIELD and not (c and r == b) else UNSET
                out[r] = K_OBJECT if t == UNSET or t == K_CLASH or t == K_NONE or self.k.mir[t] < 0 else have if t == K_ANY and have in [K_SMALL, K_FLOAT] else K_SMALL if t == K_INT else t
        return out

    def begin_gen(self) -> None:
        """The generator goes on behind the yield at which it is: its registers are read."""
        m = self.b
        no: list[int] = []
        self.own = m.params[2]
        at = self.core("and", [self.core("load word in vm", [self.offset(self.own, G_PC)]), m.number(T_I64, 0xFFFFFFFF)])
        places = [self.at[s[-1]] for s in [self.block(x) for x in self.starts if self.body[x]] if self.suspends(s[-1]) and self.before[self.at[s[-1]]]]
        if len(places) > MOST_YIELDS:
            raise Refused("many yields")
        for pc in places:
            here, other = m.branch(self.core("none of", [at, m.number(T_I64, pc)]), -1, no, -1, no)
            m.enter([here], no, 0)
            self.pc = pc
            want = list(self.before[pc][0])
            for other_way in self.before[pc][1:]:
                for r in range(len(want)):
                    if want[r] != other_way[r]:
                        want[r] = K_ANY if self.known[pc][r] == K_ANY else K_INT
            self.regs = [UNSET] * self.f.nregs
            self.env = [-1] * self.f.nregs
            for r in range(self.f.nregs):
                if want[r] != UNSET:
                    plain = self.known[pc][r]
                    self.regs[r] = K_ANY if plain == K_ANY else K_INT if want[r] == K_SMALL else want[r]
                    self.env[r] = self.load(r, self.regs[r], self.registers())
                    self.held_there[self.env[r]] = r
            self.failed = self.leaves(pc, self.regs, True)
            now = list(self.regs)
            for r in range(self.f.nregs):
                if want[r] != UNSET and want[r] != self.regs[r]:
                    x = self.tested("py::any::try_int" if want[r] == K_SMALL else "py::any::try_float", [self.env[r]])[0] if self.regs[r] == K_ANY else self.env[r]
                    if self.regs[r] == K_INT:
                        self.tested("py::int::large", [x])
                    self.env[r] = x
                    self.held_there[x] = r
                    now[r] = want[r]
            self.regs = now
            self.regs_after = list(now)
            self.failed = None
            self.go(pc)
            m.enter([other] if other >= 0 else no, no, 0)
        m.give([m.number(T_I64, 0), m.number(T_I64, OTHER)])

    def registers(self) -> int:
        return self.offset(self.own, self.gen_header)

    def vm_word(self, r: int, t: int) -> int:
        """What the VM's register r holds, whose type is t for the VM."""
        have = self.get(r)
        if have == K_NONE:
            return self.b.number(T_I64, 0)
        x = self.have(r)
        if have == K_OBJECT or have == K_ANY or self.k.mir[have] == self.k.ref:
            return x if have == K_ANY else self.core("word of", [x])
        if t == K_ANY:
            return self.convert(self.tested("py::int::try_short", [x])[0], K_SMALL, K_ANY) if have <= K_INT else self.convert(x, have, K_ANY)
        if t == K_CLASH or t == UNSET or self.k.mir[t] != self.k.mir[have]:
            raise Refused("a value of a type that is not known")
        return self.core("bits of", [x]) if have == K_FLOAT else self.core("select", [x, self.b.number(T_I64, 2), self.b.number(T_I64, 0)]) if have == K_BOOL else x

    def yields(self, pc: int) -> None:
        """YIELD: the registers that are read later go into the generator, and the unit ends with the value."""
        m = self.b
        _, a, b, c = self.parts(pc)
        nxt = self.at[pc]
        self.fails()
        # (and what the handlers around it read, of an exception that is thrown in here)
        caught = 0
        for h in self.f.handlers:
            if h.start <= pc < h.end:
                caught |= self.wanted_by(h)
        if (self.live[nxt] | caught) >> self.image.functions[self.f.name].nregs:
            raise Refused("a register that a generator has no room for")
        some = [(r, self.vm_word(r, self.known[nxt if self.live[nxt] >> r & 1 else pc][r])) for r in range(self.f.nregs) if (self.live[nxt] | caught) >> r & 1 and not (c and r == b)]
        value = self.vm_word(a, self.known[pc][a])
        for r, x in some:
            if self.held_there.get(m.find(self.env[r]), -1) != r or self.env[r] < 0:
                self.core("store word in vm", [x, self.offset(self.registers(), 8 * r)])
        self.core("store word in vm", [m.number(T_I64, nxt | self.image.functions[self.f.name].nregs << 32 | (b if c else -1) << 48), self.offset(self.own, G_PC)])
        self.core("store word in vm", [m.number(T_I64, 1), self.offset(self.own, G_STATE)])
        self.core("store word in vm", [m.number(T_I64, 0), self.offset(self.own, G_CALLER)])
        self.returns = True
        m.give([value, m.number(T_I64, 0)])

    # ---- ways out

    def in_function(self, pc: int) -> int:
        """Where the VM is at a pc behind a body, where its result is made an Any: at the return, which does that there."""
        i = self.f.region(pc) if self.f.regions else -1
        if i < 0 or pc < self.f.regions[i].end:
            return pc
        for p in range(self.f.regions[i].start, self.f.regions[i].end):
            if self.at[p] >= 0 and self.f.code[p] & 255 == JMP and self.jump(p) == pc:
                return p
        raise Refused("a way out behind a body")

    def leaves(self, pc: int, kinds: list[int], counts: bool) -> Way:
        pc = self.in_function(pc)
        w = Way(pc, self.b.block([]), list(self.env), list(kinds), counts)
        self.out.append(w)
        return w

    def fails(self) -> Way:
        if self.failed is None:
            self.failed = self.leaves(self.pc, self.regs, True)
        return self.failed

    def place(self, which: int) -> int:
        return self.b.symbol(T_PTR, PLACES[which] if which < SEEN else f"vm {which}")

    def forces(self) -> bool:
        return self.fail == -2 or self.guards == self.fail

    def force(self, failed: int) -> int:
        """A test: `failed`, or it is this guard's turn."""
        n = self.core("load word", [self.place(COUNT)])
        self.core("store word in vm", [self.core("add", [n, self.b.number(T_I64, 1)]), self.place(COUNT)])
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

    def item(self, xs: int, i: int) -> int:
        """The place of an item. A negative index is not looked for until one was met here."""
        m = self.b
        x = m.find(i)
        if self.pc | NEGATIVE in self.seen_words or m.what[x] == INT and m.num[x] < 0:
            return super().item(xs, i)
        before = self.failed
        self.failed = self.leaves(self.pc, self.regs, True)
        self.failed.last = self.pc | NEGATIVE
        self.guard(self.core("set", [self.core("and", [i, m.number(T_I64, 1)]), m.number(T_I64, 0)]))
        k = self.core("ashr", [i, m.number(T_I64, 1)])
        self.guard(self.core("not under", [k, self.core("load word in size", [self.offset(xs, 16)])]))
        self.failed = before
        return k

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
        if to == K_ANY and self.is_tuple(t):
            return self.boxed_tuple(x, t)
        if to == K_ANY and t <= K_INT:  # (it was tested where it was made)
            return self.op("py::any::of_small", [x])[0]
        return super().convert(x, t, to)

    def core_shape(self, name: str) -> int:
        kit = self.kit
        i64 = kit.types[T_I64]
        if name in ["add", "and", "mul", "shl", "xor", "sub", "lshr", "ashr"]:
            return kit.simple(name, i64, [T_I64, T_I64], [T_I64])
        if name == "above":
            return kit.simple("icmp", i64, [T_I64, T_I64], [T_I8], "ugt")
        if name == "either":
            return kit.simple("or", i64, [T_I64, T_I64], [T_I64])
        if name == "none of":
            return kit.simple("icmp", i64, [T_I64, T_I64], [T_I8], "eq")
        if name == "not under":
            return kit.simple("icmp", i64, [T_I64, T_I64], [T_I8], "uge")
        if name == "not below":
            return kit.simple("icmp", i64, [T_I64, T_I64], [T_I8], "sge")
        if name == "is set":
            return kit.simple("icmp", i64, [T_I64, T_I64], [T_I8], "ne")
        if name == "bits of":
            return kit.simple("bitsf", i64, [T_F64], [T_I64])
        if name == "float of":
            return kit.simple("fbits", kit.types[T_F64], [T_I64], [T_F64])
        if name == "ref of":
            return kit.simple("itop", kit.types[T_PTR], [T_I64], [T_PTR])
        if name == "word of":
            return kit.simple("ptoi", i64, [T_PTR], [T_I64])
        if name == "load byte":
            return kit.simple("load", kit.types[T_I8], [T_PTR], [T_I8])
        return super().core_shape(name)

    # ---- the instructions

    def one(self, pc: int) -> None:
        op, a, b, _ = self.parts(pc)
        if (op == BOX or op == DYN2) and self.by_any(pc) == UNSET:
            self.fails()  # (with what the registers hold before)
        if op == IS:
            _, _, b, c = self.parts(pc)
            same = self.b.number(T_I8, 0)
            if self.words(b, c):
                same = self.core("none of", [self.as_word(b, True), self.as_word(c, True)])
            self.env[a] = same
            return
        if op == GEN:
            return
        if op == YIELD:
            self.yields(pc)
            return
        if op == LOADI and a in self.rooms(pc):
            self.env[a] = self.nothing_of(self.k.ref)
            return
        if op == SHARE or op == APPEND:  # (s += t, into the object of s where it has room: str.cpp, append_pieces)
            room = self.beside(pc)[0]
            texts = [self.read(a, self.k.ref), self.read(room, self.k.ref)]
            if op == SHARE:
                self.runtime(f"vm {Q_SHARE}", texts, [T_PTR, T_PTR], [], ["writes(vm)"])
                self.env[room] = self.nothing_of(self.k.ref)
            else:
                out = self.runtime(f"vm {Q_APPEND}", [*texts, self.read(b, self.k.ref)], [T_PTR, T_PTR, T_PTR], [T_PTR, T_PTR], ["writes(vm)"])
                self.env[a], self.env[room] = out, out + 1
                # (where it grew, the object before is free already, and the collector looks at what the VM's register holds, or the generator's)
                self.core("store word in vm", [out, self.offset(self.file, 8 * a)])
                self.dirty |= 1 << a
                if self.gen and a < self.image.functions[self.f.name].nregs:
                    self.core("store word in vm", [out, self.offset(self.registers(), 8 * a)])
            return
        if op == CALLN and self.f.code[pc + 1] == self.walk:
            self.walks(pc)
            return
        if op == BOX and self.is_tuple(self.regs_after[a]) or op == UNBOX and self.is_tuple(self.regs_after[a]) and self.get(b) == self.regs_after[a]:
            self.env[a] = self.have(b)
            return
        if op == UNBOX and self.regs_after[a] == K_BOOL:
            if self.get(b) == K_ANY:
                self.fails()
                x = self.have(b)
                self.guard(self.core("is set", [self.core("and", [x, self.b.number(T_I64, -2)]), self.b.number(T_I64, 6)]))
                self.env[a] = self.core("none of", [x, self.b.number(T_I64, 7)])
            else:
                self.env[a] = self.have(b)
            return
        if op == UNBOX and self.get(b) == K_ANY and self.regs_after[a] in [K_SMALL, K_FLOAT]:
            self.fails()
            self.env[a] = self.tested("py::any::try_int" if self.regs_after[a] == K_SMALL else "py::any::try_float", [self.have(b)])[0]
            return
        if op == UNBOX and self.is_tuple(self.regs_after[a]):  # (the VM makes it of the Anys)
            self.hand_over(pc)
            raised = self.runtime(f"vm {UNBOXES}", [*self.where(pc), self.place(CELL + pc)], [T_PTR, T_PTR, T_PTR, T_PTR], [T_I64], ["raises", "writes(vm)"])
            self.raises_if(pc, raised)
            self.dirty |= 1 << a
            self.env[a] = self.core("load ref in vm", [self.offset(self.file, 8 * a)])
            return
        if op == NOTNONE:
            if self.get(a) == K_NONE or self.get(a) > K_BOOL:
                self.guard(self.core("none of", [self.as_word(a, True), self.b.number(T_I64, 0)]))
            return
        if self.by_any(pc) != UNSET:
            self.any_op(pc)
            return
        if self.more(pc):
            return
        super().one(pc)
        # an int that goes where the VM has an Any: it has to fit one
        if (op == BOX or op == DYN2) and self.regs_after[a] <= K_INT and self.regs_after[a] >= 0:
            self.env[a] = self.tested("py::int::try_short", [self.env[a]])[0]

    def more(self, pc: int) -> bool:
        """The instructions that touch objects; False: it is another. What stores comes last: where a guard fails nothing was done."""
        op, a, b, c = self.parts(pc)
        n = self.f.code[pc] >> 16
        gives = self.regs_after[a]
        if op == INTO:
            if c:
                into = self.f.regions[self.f.region(self.jump(pc))]
                table = self.core("load ptr in fixed", [self.offset(self.core("load ptr in fixed", [self.read(a, self.k.ref)]), self.vtable)])
                self.guard(self.core("is set", [self.core("load word in fixed", [self.offset(table, 8 * into.slot)]), self.core("word of", [self.place(FUNCTION + into.function)])]))
            self.go(self.jump(pc))
        elif op == DYNTO:
            self.env[a] = self.env[b]
        elif op == CALL or op == CALLV:
            self.call_unit(pc)
        elif op == CALLF:
            self.call_value(pc)
        elif op == UNBOX and self.opens(pc):
            self.open_any(pc)
        elif op == RET or op == RET0:
            self.unit_return(pc, op, a)
        elif op == LOADK and self.large(n):
            self.env[a] = self.core("load word in fixed", [self.place(CONSTANT + n)])
        elif op == LOADK and gives != K_FLOAT and gives != K_ANY and self.k.mir[gives] == self.k.ref:
            self.env[a] = self.core("load ref in fixed", [self.place(CONSTANT + n)])
        elif (op in [SHL, SHR, DIVI, ABSI] or op == DYN and self.get(b) == K_ANY or op == TRUTH and self.truth_of(pc) != 0
              or op == EQT and self.numbers(self.get(b), self.get(c)) and not self.f.code[pc + 1] >> 30 & 1):
            self.unit_value(pc, op, a, b, c)
        elif op == CHECK:
            if self.get(a) != K_BOOL:
                raise Refused("a test of what is no bool")
            self.guard(self.core("not", [self.have(a), self.b.number(T_I8, 0)]))
        elif op in [GETF, GETFC, TGET, GETG]:
            self.unit_read(pc, op, a, b, c, n, gives)
        elif op in [SETF, SETFS, SETG, LGET, LSET, LSETI, LSETR, LSETF, LSETB, LAPPEND] or LAPPENDI <= op <= LAPPENDR or op == DYN2 and self.dynamic_op(pc) == D_ITEM:
            self.unit_store(pc, op, a, b, c, n, gives)
        elif op == EQS or op == NES or op == EQT and self.asks_eqt(pc):
            self.unit_equal(pc, op, a, b, c)
        elif (op == NEW or op == NEWLIST) and self.makes(pc):
            pass
        elif op == RESUME:
            self.steps(pc)
        elif op == POWF and self.get(b) == K_FLOAT and self.get(c) == K_FLOAT:
            which, given = self.power(self.have(b), self.have(c))
            self.env[a] = self.quickly(pc, which, given, K_FLOAT)
        elif op == F2I and self.get(b) == K_FLOAT:
            self.env[a] = self.quickly(pc, Q_TO_INT, [self.have(b)], K_INT)
        elif op == ISINST and (self.get(b) == K_NONE or self.k.mir[self.get(b)] == self.k.ref):
            self.env[a] = self.instance(pc)
        elif op == CALLN and self.fills(pc):
            pass
        elif (op == CALLN or op == LSLICE) and self.quick(pc):
            pass
        elif op == CALLN and self.known_native(pc):
            pass
        elif op in [FUNC, BIND, BINDV, NEWTUP] and self.makes_other(pc):
            pass
        elif HELPED[op] or op == EQT or op == TRUTH:
            self.unit_helped(pc, op, a, gives)
        else:
            return False
        return True

    def unit_return(self, pc: int, op: int, a: int) -> None:
        """RET and RET0 of a whole function's unit."""
        if not self.whole:
            raise Refused("a return")
        zero = self.b.number(T_I64, 0)
        if self.gen:
            x = self.vm_word(a, self.known[pc][a]) if op == RET else zero
            self.runtime(f"vm {Q_GEN_END}", [self.own], [T_PTR], [], ["writes(vm)"])
            self.b.give([x, self.b.number(T_I64, ENDS)])
        elif self.result == K_NONE:
            self.b.give([zero])
        else:
            self.b.give([self.stored(a, self.result) if op == RET else self.nothing_of(self.passed(self.result)), zero])
        self.returns = True

    def unit_value(self, pc: int, op: int, a: int, b: int, c: int) -> None:
        """What is computed from registers alone: a shift, len() of an Any, a comparison of numbers, a division, abs() and a truth."""
        if op == SHL or op == SHR:
            self.env[a] = self.tested("py::int::try_shl" if op == SHL else "py::int::try_shr", [self.read(b, self.k.int), self.read(c, self.k.int)])[0]
        elif op == DYN and self.get(b) == K_ANY:
            self.env[a] = self.length(pc)
        elif op == EQT and self.numbers(self.get(b), self.get(c)) and not self.f.code[pc + 1] >> 30 & 1:
            which = self.f.code[pc + 1] >> 31  # (not equal)
            t, u = self.get(b), self.get(c)
            if t <= K_INT and u <= K_INT:
                self.env[a] = self.compared(which, self.have(b), self.have(c), False, self.small_ones(b, c))
            else:
                x = self.number(t, self.have(b), True)
                self.env[a] = self.compared(which, x, self.number(u, self.have(c), True), True)
        elif op == DIVI:
            x = self.number(self.get(b), self.read(b, self.k.int), True)
            self.env[a] = self.checked("py::float::div", [x, self.number(self.get(c), self.read(c, self.k.int), True)])
        elif op == ABSI:
            x = self.read(b, self.k.int)
            y = self.tried("py::int::sub", [self.small(0), x])
            self.env[a] = self.core("select", [self.op("py::int::fast_lt", [x, self.small(0)])[0], y, x])
        elif op == TRUTH and self.truth_of(pc) == 3:
            t = self.get(b)
            if t == K_BOOL:
                self.env[a] = self.have(b)
            elif t == K_FLOAT:
                self.env[a] = self.core("fcmp ne", [self.have(b), self.b.real(T_F64, 0.0)])
            else:
                self.env[a] = self.core("set", [self.have(b), self.b.number(T_I64, 0)])
        elif op == TRUTH and self.truth_of(pc) == 4:
            size = self.core("load word", [self.offset(self.read(b, self.k.ref), 8)])
            self.env[a] = self.core("set", [self.core("shl", [size, self.b.number(T_I64, 2)]), self.b.number(T_I64, 0)])
        else:
            x = self.op("py::list::len", [self.read(b, self.k.ref)])[0] if self.truth_of(pc) == 1 else self.as_word(b, True)
            self.env[a] = self.core("set", [x, self.b.number(T_I64, 0)])

    def unit_read(self, pc: int, op: int, a: int, b: int, c: int, n: int, gives: int) -> None:
        """A field, an item of a tuple or a global read."""
        if op == GETF or op == GETFC:
            p = self.read(b, self.k.ref)
            if op == GETFC:
                self.guard(self.unset(p, c))
            self.env[a] = self.loaded_from(pc, self.offset(p, self.header + 8 * c), self.field(b, c), gives, "field")
        elif op == TGET and self.get(b) == K_ANY:  # (what was taken apart: unpack)
            x = self.apart_items[c] if pc <= self.apart_to else self.core("load word in fixed", [self.offset(self.core("ref of", [self.have(b)]), 16 + 8 * c)])
            self.env[a] = self.recorded_as(pc, x, gives)
        elif op == TGET:
            self.env[a] = self.loaded_from(pc, self.offset(self.read(b, self.k.ref), self.header + 8 * c), self.given(pc), gives, "fixed")
        else:
            self.env[a] = self.loaded_from(pc, self.place(GLOBAL + n), self.given(pc), gives, "global")

    def unit_store(self, pc: int, op: int, a: int, b: int, c: int, n: int, gives: int) -> None:
        """A field or a global written; an item of a list read or written, and one appended."""
        if op == SETF or op == SETFS:
            p = self.read(a, self.k.ref)
            t = self.field(a, b)
            x = self.stored(c, t)
            if op == SETFS:
                self.records(p, b)
            self.put_word(x, self.mir(t), self.offset(p, self.header + 8 * b), "field")
            self.shade(c, x)
        elif op == SETG:
            t = self.k.at(self.image.globals[n][1])
            self.put_word(self.stored(a, t), self.mir(t), self.place(GLOBAL + n), "global")
        elif op == LGET or op == DYN2 and self.dynamic_op(pc) == D_ITEM:
            xs = self.words_list(b)
            x = self.op("py::list::get<any>", [xs, self.item(xs, self.read(c, self.k.int))])[0]
            self.env[a] = self.recorded_as(pc, x, gives)
        elif op == LSET or op == LSETI or op == LSETR or op == LSETF or op == LSETB:
            xs = self.words_list(a) if op == LSET else self.read(a, self.k.ref)
            x = self.stored(c, self.item_type(op, LSETI))
            self.op(f"py::list::set<{self.item_word(op, LSETI)}>", [xs, self.item(xs, self.read(b, self.k.int)), x])
            self.shade(c, x)
        else:
            xs = self.words_list(a) if op == LAPPEND else self.read(a, self.k.ref)
            x = self.stored(b, self.item_type(op, LAPPENDI))
            room, full = self.b.branch(self.op("py::list::full", [xs])[0], -1, [], -1, [])
            none: list[int] = []
            ways: list[int] = []
            if room >= 0:
                self.b.enter([room], none, 0)
                if op != LAPPENDB:  # (the first item: with room for three more)
                    first, more = self.b.branch(self.core("none of", [self.core("load word in size", [self.offset(xs, 24)]), self.b.number(T_I64, 0)]), -1, none, -1, none)
                    rest = [more]
                    self.b.enter([first], none, 0)
                    self.may_make(rest)
                    self.new_items(xs, [self.core("bits of", [x]) if op == LAPPENDF else self.core("word of", [x]) if self.mir(self.item_type(op, LAPPENDI)) == self.k.ref else x], rest, 4)
                    ways.append(self.b.go(-1, []))
                    self.b.enter([e for e in rest if e >= 0], none, 0)
                self.do(pc)
                ways.append(self.b.go(-1, []))
            if full >= 0:
                self.b.enter([full], none, 0)
                self.op(f"py::list::append<{self.item_word(op, LAPPENDI)}>", [xs, x])
                self.shade(b, x)
                ways.append(self.b.go(-1, []))
            self.b.enter([e for e in ways if e >= 0], none, 0)

    def unit_equal(self, pc: int, op: int, a: int, b: int, c: int) -> None:
        """==, != of strs and of objects, by what is in them where that is short, else by the VM."""
        self.fails()  # (with what the registers hold before)
        m = self.b
        no: list[int] = []
        slow: list[int] = []
        turned = op == NES or op == EQT and self.f.code[pc + 1] >> 31 == 1
        if self.get(b) <= K_BOOL or self.get(c) <= K_BOOL:  # (a number beside an Any)
            slow.append(m.go(-1, no))
            done: list[int] = []
        else:
            done = self.compared_objects(pc, slow, turned) if op == EQT and self.of_classes(pc) else self.compared_texts(pc, slow, turned)
        m.enter(slow, no, 0)
        self.hand_over(pc)
        said = self.runtime(f"vm {EQUAL}", [*self.where(pc), self.place(CELL + pc)], [T_PTR, T_PTR, T_PTR, T_PTR], [T_I64], ["raises", "writes(vm)"])
        if op == EQT:
            self.guard(self.core("none of", [said, m.number(T_I64, 2)]))
            self.raises_if(pc, said)
        self.dirty |= 1 << a
        done.append(m.go(-1, [self.loaded_from(pc, self.offset(self.file, 8 * a), K_BOOL, K_BOOL, "vm")]))
        self.env[a] = m.enter([e for e in done if e >= 0], [T_I8], 1)[0]

    def unit_helped(self, pc: int, op: int, a: int, gives: int) -> None:
        """An instruction that the VM's function does, as for the interpreter."""
        if op == TRUTH or op == CALLN and self.native(pc).effects is None and may_call(self.image.natives[self.f.code[pc + 1]]):
            self.hand_over(pc)
            said = self.asks_vm(pc, self.b.number(T_I64, 0))
            way = self.leaves(pc, self.regs, False)
            _, on = self.b.branch(self.core("none of", [said, self.b.number(T_I64, 2)]), way.block, [], -1, [])
            self.b.enter([on] if on >= 0 else [], [], 0)
            self.raises_if(pc, said)
        else:
            self.do(pc)
        if op == CALLN and gives != K_NONE and self.given(pc) == K_ANY:
            self.dirty |= 1 << a
            x = self.core("load any in vm", [self.offset(self.file, 8 * a)])
            self.behind(pc, a, x, len(self.env))
            self.env[a] = self.recorded_as(pc, x, gives)
        elif WRITES[op]:
            self.dirty |= 1 << a
            self.env[a] = self.loaded_from(pc, self.offset(self.file, 8 * a), gives if gives > K_FLOAT else self.given(pc), gives, "vm") if gives != K_NONE else -1

    # ---- operations on lists, and steps of iterators

    def held_from(self, pc: int, pcs: list[int]) -> None:
        """Whether the slice at `pc` is only read by what comes next in its block (`pcs`), up to where it is stored into another list: then
        no list is made of it, nor of its copies. As nothing is done to any other list before, a guard on the way leaves before the slice."""
        found: dict[int, int] = {}
        holds: dict[int, int] = {}  # by register: the number of such a value
        gone: list[int] = []  # values that were copied or added
        n = 0
        for at in pcs:
            if at < pc:
                continue
            op, a, b, c = self.parts(at)
            some = [r for r in range(self.f.nregs) if self.masks[at] >> r & 1 and r in holds]
            if any([holds[r] in gone for r in some]):
                return
            name = self.image.natives[self.f.code[at + 1]] if op == CALLN else ""
            if op == LSLICE or name == "slice3":
                if some or n == MOST_HELD or self.list_kind(a if op == CALLN else b) < 0:
                    return
                found[at] = holds[a] = n
                n += 1
                continue
            if op == MOV and some:
                holds[a] = holds[b]
                continue
            if name == "list.copy" and some:
                gone.append(holds[a])
                found[at] = holds[a] = n
                n += 1
                if n > MOST_HELD:
                    return
                continue
            if name == "list.extend" and a in holds and a + 1 in holds and holds[a] != holds[a + 1]:
                gone.append(holds[a + 1])
                holds.pop(a)
                continue
            if name == "list.set_slice" and a not in holds and some == [a + 4] and not any([self.stop[p] for p in pcs if pc <= p <= at]):
                last = self.at[at]
                if last < len(self.live) and not any([self.live[last] >> r & 1 for r in holds if r != a]):
                    self.unmade.update(found)
                    self.redo_to = at
                    if n == 1:
                        self.splices[at] = pc
                return
            if some or op not in PURE:
                return
            if a in holds:
                holds.pop(a)

    def splice(self, xs: int, given: list[int], flags: int, lent: list[int], word: int) -> int:
        """xs[..] = ys[..]: in one call, if the steps are 1 and 1 or -1, and one bound is left out; else in two."""
        m = self.b
        p, i64 = T_PTR, T_I64
        steps = [m.find(given[2]), m.find(lent[3])]
        some = [x for x, absent in [(given[0], flags & 1), (given[1], flags & 2), (lent[1], lent[4] & 1), (lent[2], lent[4] & 2)] if not absent]
        if all([m.what[x] == INT for x in steps]) and m.num[steps[0]] == 2 and m.num[steps[1]] in [2, -2] and len(some) < 4:
            how = flags & 3 | (lent[4] & 3) << 2 | (16 if m.num[steps[1]] < 0 else 0)
            some += [m.number(i64, 0)] * (3 - len(some))
            return self.runtime(f"vm {SPLICES + how}", [xs, lent[0], *some], [p, p, i64, i64, i64], [i64])
        ys = self.runtime(f"vm {Q_SLICE}", [*lent[:4], m.number(i64, lent[4]), word], [p, i64, i64, i64, i64, p], [p], ["writes(vm)"])
        self.guard(self.core("is set", [self.core("word of", [ys]), m.number(i64, 0)]))
        return self.runtime(f"vm {Q_SET_SLICE}", [xs, *given, m.number(i64, flags), ys], [p, i64, i64, i64, i64, p], [i64])

    def beyond(self, pc: int, r: int) -> bool:
        """Whether register r has a constant that is beyond any list's end, put there in this block."""
        s = [s for s in self.starts if s <= pc][-1]
        out = False
        for p in self.block(s):
            if p >= pc:
                break
            if self.writes(p) == r or r in self.beside(p):
                k = self.f.code[p] >> 16
                x = self.image.constants[k] if self.f.code[p] & 255 == LOADK and k not in self.image.raw else 0
                out = isinstance(x, int) and x >= 1 << 61
        return out

    def list_kind(self, r: int) -> int:
        """The kind of the list in register r, if its items are words; or -1."""
        t = self.regs[r]
        if t < 0 or self.k.all[t][0] != im.LIST or self.k.all[t][2] == 3 or self.k.all[t][2] > 4 or self.k.mir[t] != self.k.ref:
            return -1
        of = self.k.all[t]
        if of[2] or not 0 <= of[1] < len(self.image.types):  # (one just made, whose kind is known; the image has 0 for all that is as wide as a word)
            return of[2]
        kind = self.k.at(of[1])
        return [1, 1, 2, -1, -1, 0][kind] if kind < K_OBJECT else 4 if self.k.mir[kind] == self.k.ref else 1 if self.k.mir[kind] == self.k.int and self.k.all[kind][0] == im.ENUM else -1

    def quick(self, pc: int) -> bool:
        """A slice, a copy and their like, by a function that takes the values themselves; where it has no answer, the VM's way."""
        op, a, b, c = self.parts(pc)
        m = self.b
        name = "slice" if op == LSLICE else self.image.natives[self.f.code[pc + 1]]
        xs = b if op == LSLICE else a
        if name not in ["slice", "slice3", "list.copy", "list.extend", "list.set_slice", "list.pop", "list.insert", "list.fill"] or name == "list.fill" and self.get(a + 2) not in [K_SMALL, K_INT]:
            return False
        kind = self.list_kind(xs)
        ints = [c, c + 1] if op == LSLICE else [a + 1, a + 2, a + 3] if name in ["slice3", "list.set_slice"] else [a + 1] if name in ["list.pop", "list.insert"] and b > 1 else []
        if kind < 0 or any([self.regs[r] not in [K_SMALL, K_INT] for r in ints]):
            return False
        self.fails()  # (with what the registers hold before)
        no: list[int] = []
        p, word, i64 = T_PTR, self.need(MADE_LIST, kind), T_I64
        given = [self.have(r) for r in ints]
        lists = self.read(xs, self.k.ref)
        one = m.number(T_I64, 1)
        after = self.regs_after[a]
        if name in ["slice", "slice3"]:
            if op == LSLICE:
                given.append(m.number(T_I64, 2))
                flags = 0
                if self.beyond(pc, c + 1):  # (xs[a:], as the compiler writes it)
                    given[1] = m.number(T_I64, 0)
                    flags = 2
            else:
                x = m.find(self.have(a + 4))
                if m.what[x] != INT:
                    return False
                flags = m.num[x] // 2
            if pc in self.unmade:
                flags |= self.unmade[pc] + 1 << 8
                if pc in self.splices.values():
                    self.lent[pc] = [lists, *given, flags]
                    self.env[a] = self.nothing_of(self.k.ref)
                    self.dirty |= 1 << a
                    return True
            if flags & 2 and flags < 4 and (flags & 1 or m.is_int(given[0], 0)) and m.is_int(given[2], 2):  # (all of it)
                out = self.runtime(f"vm {Q_COPY}", [lists, word], [p, p], [p], ["writes(vm)"])
            else:
                out = self.runtime(f"vm {Q_SLICE}", [lists, *given, m.number(T_I64, flags), word], [p, i64, i64, i64, i64, p], [p], ["writes(vm)"])
        elif name == "list.copy":
            out = self.runtime(f"vm {Q_COPY}", [lists, word], [p, p], [p], ["writes(vm)"])
        elif name == "list.extend":
            if self.list_kind(a + 1) != kind:
                return False
            out = self.runtime(f"vm {Q_EXTEND}", [lists, self.read(a + 1, self.k.ref), word], [p, p, p], [i64])
        elif name == "list.set_slice":
            x = m.find(self.have(a + 5))
            if m.what[x] != INT or self.list_kind(a + 4) != kind:
                return False
            flags = m.num[x] // 2
            if pc in self.splices and self.splices[pc] in self.lent:
                out = self.splice(lists, given, flags, self.lent[self.splices[pc]], word)
            else:
                out = self.runtime(f"vm {Q_SET_SLICE}", [lists, *given, m.number(T_I64, flags), self.read(a + 4, self.k.ref)], [p, i64, i64, i64, i64, p], [i64])
        elif name == "list.fill":
            out = self.runtime(f"vm {Q_FILL}", [lists, self.item_words([a + 1], kind)[0], self.have(a + 2), word], [p, i64, i64, p], [i64])
        elif name == "list.pop":
            at = given[0] if given else m.number(T_I64, -2)
            out = self.runtime(f"vm {Q_POP}", [lists, at, word], [p, i64, p], [i64, i64]) + 1
        else:
            x = self.item_words([a + 2], kind)[0]
            out = self.runtime(f"vm {Q_INSERT}", [lists, given[0], x, word], [p, i64, i64, p], [i64])
        slices = name in ["slice", "slice3", "list.copy"]
        if name == "list.set_slice":
            way = self.leaves(pc, self.regs, False)
            way.raises = True
            _, on = m.branch(self.core("above", [out, one]), way.block, no, -1, no)
            m.enter([on] if on >= 0 else no, no, 0)
        gives: list[int] = [self.k.ref] if slices else [self.mir(after)] if name == "list.pop" else []
        some = [out] if slices else [self.from_word(out - 1, after)] if name == "list.pop" else no
        far, on = m.branch(self.core("none of", [self.core("word of", [out]) if slices else out, m.number(T_I64, 0)]), -1, no, -1, some)
        m.enter([far] if far >= 0 else no, no, 0)
        self.do(pc)
        if gives:
            some = [self.core(f"load {'ref' if gives[0] == self.k.ref else 'float' if gives[0] == T_F64 else 'word'} in vm", [self.offset(self.file, 8 * a)])]
        got = m.enter([e for e in [on, m.go(-1, some)] if e >= 0], gives, len(gives))
        self.dirty |= 1 << a
        if gives:
            self.env[a] = got[0]
            if name == "list.pop" and self.given(pc) == K_ANY:
                self.behind(pc, a, got[0], len(self.env))
                self.env[a] = self.recorded_as(pc, got[0], after)
        elif after != K_NONE:
            self.env[a] = self.nothing_of(self.passed(after))
        return True

    def from_word(self, x: int, t: int) -> int:
        """The word of a register of the VM's that holds a value of type t, as that."""
        m = self.mir(t)
        return self.core("float of", [x]) if m == T_F64 else self.core("ref of", [x]) if m == self.k.ref else self.core("set", [x, self.b.number(T_I64, 0)]) if m == T_I8 else x

    def stepped(self, pc: int) -> int:
        """RESUME: the type of what it gives."""
        _, a, b, c = self.parts(pc)
        mode = self.f.code[pc + 1] & 127
        gen = self.type_of(b)[0] == 11
        # (4: that what it gives is taken apart at once, which is the VM's matter: mir_step)
        if self.get(b) != K_ANY and not gen or mode not in [1, 5, 6] or self.f.code[pc + 1] >> 7 & ~4 or mode != 5 and self.known[pc][c] != K_NONE:
            raise Refused("a generator")
        if mode == 5:
            return K_NONE
        test = self.at[pc]
        op, r, _, _ = self.parts(test)
        # (at the end it is no value: whoever reads it then wants what the iterator gave)
        kept = op != JT or r != a + 1 or self.live[self.jump(test)] >> a & 1 == 1
        t = K_ANY
        if gen and mode == 1:
            of = self.type_of(b)
            t = self.k.at(of[1]) if len(of) > 1 else UNSET
            if t == UNSET and not kept and self.f.code[self.at[test]] & 255 == MOV and self.f.code[self.at[test]] >> 16 & 255 == a:  # (the loop's variable)
                t = self.declared(self.at[test], self.f.code[self.at[test]] >> 8 & 255)
            if t == UNSET or t == K_NONE or self.k.mir[t] < 0 or t != K_ANY and kept:
                raise Refused("a generator of what is not known")
        if t != K_ANY or kept or pc not in self.seen_words:
            return t
        held = self.inside(self.seen_words[pc])[0]
        return K_SMALL if held == K_INT else K_ANY if held in [K_BOOL, K_NONE] else held

    def resumes(self, pc: int, gens: list[int], slow: list[int], ways: list[int]) -> None:
        """A generator, the parameter of these edges, goes on by its unit up to its next yield, or its end."""
        m = self.b
        _, a, _, _ = self.parts(pc)
        mode = self.f.code[pc + 1] & 127 if self.type_of(self.parts(pc)[2])[0] == 11 else 6
        no: list[int] = []
        zero = m.number(T_I64, 0)
        g = m.enter([e for e in gens if e >= 0], [T_PTR], 1)[0]
        if m.here < 0:
            return
        state = self.core("and", [self.core("load word", [self.offset(g, G_STATE)]), m.number(T_I64, 0xFF)])
        of = self.core("load word in fixed", [self.offset(g, 8)])
        unit = -1
        frame = self.offset(self.frame, FRAME * (len(self.open_at(pc)) + 1))
        for k in range(5):  # (it is new, or at a yield; of the function that was met here; which has a unit; it handles no exception; there is room)
            if k == 0:
                bad = self.core("above", [state, m.number(T_I64, 1)])
            elif k == 1:
                bad = self.core("is set", [of, self.core("load word", [self.place(CELL + pc)])])
            elif k == 2:
                unit = self.core("load word", [self.offset(of, self.unit_at + 32)])
                bad = self.core("none of", [unit, zero])
            elif k == 3:
                bad = self.core("is set", [self.core("load word", [self.offset(g, G_EXC)]), zero])
            else:
                bad = self.core("not under", [self.core("word of", [frame]), self.core("load word", [self.place(UNIT_LAST)])])
            left, on = m.branch(bad, -1, no, -1, no)
            slow.append(left)
            m.enter([on] if on >= 0 else no, no, 0)
        gets = self.core("lshr", [self.core("load word", [self.offset(g, G_PC)]), m.number(T_I64, 48)])
        none, some = m.branch(self.core("none of", [gets, m.number(T_I64, 0xFFFF)]), -1, no, -1, no)
        m.enter([some] if some >= 0 else no, no, 0)
        self.core("store word in vm", [zero, self.offset(self.core("ptradd", [g, self.core("shl", [gets, m.number(T_I64, 3)])]), self.gen_header)])
        m.enter([e for e in [none, m.go(-1, no)] if e >= 0], no, 0)
        for at, x in [(G_STATE, m.number(T_I64, 2)), (G_CALLER, self.core("load word", [self.core("load ptr", [self.place(Q_HANDLING)])])), (G_NONE, m.number(T_I64, 1))]:
            self.core("store word in vm", [x, self.offset(g, at)])
        self.calls = True
        window = self.above(pc)
        out = self.runtime("@", [unit, self.offset(self.file, 8 * window), frame, g], [T_I64, T_PTR, T_PTR, T_PTR], [T_I64, T_I64])
        status = out + 1
        good, other = m.branch(self.core("none of", [status, zero]), -1, [out, m.number(T_I8, 0)], -1, no)
        ways.append(good)
        m.enter([other] if other >= 0 else no, no, 0)
        ended, other = m.branch(self.core("none of", [status, m.number(T_I64, ENDS)]), -1, [out, m.number(T_I8, 1)], -1, no)
        ways.append(ended)
        m.enter([other] if other >= 0 else no, no, 0)
        way = self.leaves(pc, self.regs, False)
        for r in [*range(window, len(way.env)), a, a + 1]:
            way.env[r], way.kinds[r] = -1, UNSET
            self.dirty |= 1 << r
        way.status, way.window, way.mode, way.gen = status, window, mode << 16, g
        nothing, _ = m.branch(self.core("none of", [status, m.number(T_I64, OTHER)]), -1, no, way.block, no)
        m.enter([nothing] if nothing >= 0 else no, no, 0)
        self.core("store word in vm", [state, self.offset(g, G_STATE)])
        self.core("store word in vm", [zero, self.offset(g, G_CALLER)])
        slow.append(m.go(-1, no))

    def steps(self, pc: int) -> None:
        """RESUME of an iterator of dynamic code: a step over a range or a list in the code, the others by the VM."""
        m = self.b
        _, a, b, _ = self.parts(pc)
        mode = self.f.code[pc + 1] & 127
        after = self.regs_after[a]
        no: list[int] = []
        slow: list[int] = []
        ways: list[int] = []
        exact: list[int] = []
        zero, one = m.number(T_I8, 0), m.number(T_I8, 1)
        nothing = m.real(T_F64, 0.0) if after == K_FLOAT else m.number(T_I64, 0)
        self.fails()  # (with what the registers hold before)
        gens: list[int] = []
        if mode != 5:
            x = self.as_word(b)
            other, on = m.branch(self.core("is set", [self.core("load word in fixed", [x]), self.core("word of", [self.place(Q_GENERATOR)])]), -1, no, -1, [x])
            if self.get(b) != K_ANY or mode == 6:
                gens.append(on)
            else:
                slow.append(m.go(-1, no) if m.here >= 0 else -1)
                m.enter([on] if on >= 0 else no, [T_I64], 1)
                slow.append(m.go(-1, no))
            m.enter([other] if other >= 0 else no, no, 0)
        if mode != 5 and self.get(b) != K_ANY:
            slow.append(m.go(-1, no))
        elif mode != 5:
            x = self.as_word(b)
            held = self.core("load word in fixed", [x])
            other, on = m.branch(self.core("is set", [held, self.core("word of", [self.need(RANGE_STEPS, 0)])]), -1, no, -1, no)
            m.enter([on] if on >= 0 else no, no, 0)
            # a range
            index = self.core("load word", [self.offset(x, 24)])
            stop, step = self.core("load word in fixed", [self.offset(x, 32)]), self.core("load word in fixed", [self.offset(x, 40)])
            left, on = m.branch(self.core("not below", [m.number(T_I64, 0), step]), -1, no, -1, no)
            slow.append(left)
            m.enter([on] if on >= 0 else no, no, 0)
            left, on = m.branch(self.core("not below", [index, stop]), -1, [m.number(T_I64, 0), one], -1, no)
            ways.append(left)
            m.enter([on] if on >= 0 else no, no, 0)
            left, on = m.branch(self.core("not under", [self.core("add", [index, m.number(T_I64, 1 << 47)]), m.number(T_I64, 1 << 48)]), -1, no, -1, no)
            slow.append(left)
            m.enter([on] if on >= 0 else no, no, 0)
            more = self.core("above", [self.core("sub", [stop, index]), step])
            self.core("store word", [self.core("select", [more, self.core("add", [index, step]), stop]), self.offset(x, 24)])
            small = self.core("shl", [index, m.number(T_I64, 1)])
            if after == K_SMALL:
                exact.append(m.go(-1, [small, zero]))
            else:
                ways.append(m.go(-1, [self.op("py::any::of_small", [small])[0], zero]))
            # a list, forwards
            m.enter([other] if other >= 0 else no, no, 0)
            left, on = m.branch(self.core("is set", [held, self.core("word of", [self.place(Q_ITERATOR)])]), -1, no, -1, no)
            slow.append(left)
            m.enter([on] if on >= 0 else no, no, 0)
            kind = self.core("and", [self.core("load word in fixed", [self.offset(x, 48)]), m.number(T_I64, 0xFFFFFFFF)])
            index = self.core("load word", [self.offset(x, 24)])
            on, left = m.branch(self.core("none of", [kind, m.number(T_I64, 1)]), -1, [self.core("load word", [self.offset(x, 8)])], -1, no)
            gens.append(on)
            m.enter([left] if left >= 0 else no, no, 0)
            back = self.core("and", [self.core("load word in fixed", [self.offset(x, 56)]), m.number(T_I64, 0xFF)])
            left, on = m.branch(self.core("is set", [self.core("either", [kind, back]), m.number(T_I64, 0)]), -1, no, -1, no)
            slow.append(left)
            m.enter([on] if on >= 0 else no, no, 0)
            xs = self.core("load word", [self.offset(x, 8)])
            left, on = m.branch(self.core("is set", [self.core("load word in fixed", [xs]), self.core("load word in fixed", [self.place(WORDS)])]), -1, no, -1, no)
            slow.append(left)
            m.enter([on] if on >= 0 else no, no, 0)
            left, on = m.branch(self.core("not under", [index, self.core("load word in size", [self.offset(xs, 16)])]), -1, no, -1, no)
            slow.append(left)
            m.enter([on] if on >= 0 else no, no, 0)
            self.core("store word", [self.core("add", [index, m.number(T_I64, 1)]), self.offset(x, 24)])
            ways.append(m.go(-1, [self.op("py::list::get<any>", [xs, index])[0], zero]))
        if mode != 5:
            self.resumes(pc, gens, slow, ways)
            m.enter([e for e in slow if e >= 0], no, 0)
        self.hand_over(pc)
        said = self.asks_vm(pc, self.core("word of", [self.place(CELL + pc)]))
        way = self.leaves(pc, self.regs, False)
        _, on = m.branch(self.core("none of", [said, m.number(T_I64, 2)]), way.block, no, -1, no)
        m.enter([on] if on >= 0 else no, no, 0)
        self.raises_if(pc, said)
        self.dirty |= 1 << a
        if mode == 5:
            return
        self.dirty |= 2 << a
        ways.append(m.go(-1, [self.core("load word in vm", [self.offset(self.file, 8 * a)]), self.load(a + 1, K_BOOL)]))
        out, ended = m.enter([e for e in ways if e >= 0], [T_I64, T_I8], 2)
        if after != K_ANY:  # (the end first: there it is nothing)
            left, on = m.branch(ended, -1, [nothing, ended], -1, no)
            m.enter([on] if on >= 0 else no, no, 0)
            exact.append(left)
        self.env[a + 1] = ended
        if self.get(b) != K_ANY and mode == 1 and self.typed_step(pc) != K_ANY:
            out = self.from_word(out, after)
        else:
            self.behind(pc, a, out, len(self.env))
            self.failed_kinds(a + 1)
            out = self.recorded_as(pc, out, after)
        if after != K_ANY:
            exact.append(m.go(-1, [out, zero]))
            out, ended = m.enter([e for e in exact if e >= 0], [self.passed(after), T_I8], 2)
        self.env[a], self.env[a + 1] = out, ended

    def typed_step(self, pc: int) -> int:
        """The type of what a generator gives, whatever was met."""
        seen = self.seen_words
        nothing: dict[int, int] = {}
        self.seen_words = nothing
        out = self.stepped(pc)
        self.seen_words = seen
        return out

    def failed_kinds(self, r: int) -> None:
        """Behind a step of an iterator: register r holds whether it ended."""
        assert self.failed is not None
        self.failed.kinds[r] = K_BOOL

    # ---- new objects

    def cell(self, room: int, size: int, slow: list[int]) -> int:
        """A cell of `size` bytes, a multiple of 8, as the collector's allocate() takes one (gc.hpp, take_cell): the next of the run that its
        size's class is in. `slow` gets the way where the run is at its end. Whoever asks has asked `may_make`, and writes all of it."""
        m = self.b
        no: list[int] = []
        p = self.core("load ptr", [room])
        on, ends = m.branch(self.core("is set", [self.core("word of", [p]), self.core("load word", [self.offset(room, 8)])]), -1, no, -1, no)
        slow.append(ends)
        m.enter([on], no, 0)
        self.core("store word in heap", [self.core("word of", [self.offset(p, size)]), room])
        return p

    def may_make(self, slow: list[int]) -> None:
        """`slow` gets the ways where the collector marks or a step of its is due: there the VM makes the objects. (The bytes were counted with the run.)"""
        m = self.b
        no: list[int] = []
        far, on = m.branch(self.core("load byte", [self.place(MARKING)]), -1, no, -1, no)
        slow.append(far)
        m.enter([on], no, 0)
        far, on = m.branch(self.core("not below", [self.core("load word", [self.place(TO_STEP)]), m.number(T_I64, 0)]), -1, no, -1, no)
        slow.append(far)
        m.enter([on], no, 0)

    def class_of(self, size: int) -> int:
        """The place of what the collector has for cells of so many bytes (gc.hpp, class_of)."""
        return self.need(MADE_CLASS, size // 8 - 1)

    def need(self, which: int, n: int) -> int:
        return self.place(MADE + (which << 40) + n)

    def put_made(self, words: list[int], p: int, at: int) -> None:
        for i in range(len(words)):
            self.core("store word in made", [words[i], self.offset(p, at + 8 * i)])

    def new_items(self, p: int, words: list[int], slow: list[int], least: int = 0) -> None:
        """Into the list at p, which is empty: its block with these, each of 8 bytes, and room for `least` of them."""
        zero = self.b.number(T_I64, 0)
        size = 16 + 8 * max(least, len(words))
        room = (size - 16) // 8
        q = self.cell(self.class_of(size), size, slow)
        self.put_made([self.core("word of", [self.need(MADE_BLOCK, 0)]), zero, *words, *[zero] * (room - len(words))], q, 0)
        n = self.b.number(T_I64, len(words))
        for at, x in [(8, self.core("word of", [self.offset(q, 16)])), (16, n), (24, self.b.number(T_I64, room))]:
            self.core("store word in size", [x, self.offset(p, at)])
        self.core("store word in made", [self.core("word of", [q]), self.offset(p, 32)])

    def item_words(self, regs: list[int], kind: int) -> list[int]:
        """What these registers hold, as items of a list of that kind."""
        out: list[int] = []
        for r in regs:
            x = self.stored(r, [K_ANY, K_INT, K_FLOAT, K_BOOL, K_OBJECT][kind])
            out.append(self.core("bits of", [x]) if kind == 2 else self.core("word of", [x]) if kind == 4 else x)
        return out

    def makes(self, pc: int) -> bool:
        """A new object, or a list of a few items, in a cell that the code takes itself; where it cannot, by the VM."""
        op, a, b, c = self.parts(pc)
        m = self.b
        zero = m.number(T_I64, 0)
        slow: list[int] = []
        gives = self.regs_after[a]
        if self.mir(gives) != self.k.ref:
            return False
        if op == NEW:
            n = self.f.code[pc] >> 16
            cls = self.image.classes.get(self.image.classrefs[n])
            if cls is None or self.header != 16 or len(cls.fields) > MOST_FIELDS:
                return False
            fields = len(cls.fields)
            size = self.header + 8 * fields
            self.may_make(slow)
            p = self.cell(self.need(MADE_ROOM, n + (fields << 20)), size, slow)
            self.put_made([self.core("word of", [self.need(MADE_TYPE, n)]), m.number(T_I64, fields), *[zero] * (size // 8 - 2)], p, 0)
        else:
            kind = self.f.code[pc + 1]
            if kind not in [0, 1, 2, 4] or c > MOST_ITEMS:
                return False
            words = self.item_words([b + i for i in range(c)], kind)
            self.may_make(slow)
            p = self.cell(self.class_of(40), 40, slow)
            self.put_made([self.core("word of", [self.need(MADE_LIST, kind)])], p, 0)
            for at in [8, 16, 24]:
                self.core("store word in size", [zero, self.offset(p, at)])
            self.put_made([zero], p, 32)
            if c:
                self.new_items(p, words, slow)
        done = [m.go(-1, [p])]
        self.by_vm_else(pc, slow, done)
        self.dirty |= 1 << a
        self.env[a] = m.enter([e for e in done if e >= 0], [self.k.ref], 1)[0]
        return True

    def makes_other(self, pc: int) -> bool:
        """A function value or a tuple."""
        op, a, b, c = self.parts(pc)
        m = self.b
        word = self.f.code[pc + 1]
        if self.header != 16 or self.mir(self.regs_after[a]) != self.k.ref or op in [FUNC, NEWTUP] and c > MOST_ITEMS:
            return False
        if op == FUNC and c == 0 and b == 1:  # (a function of a module: one value for all)
            self.env[a] = self.need(FUNCTION_VALUE, word)
            return True
        zero = m.number(T_I64, 0)
        slow: list[int] = []
        if op == NEWTUP:
            head = [self.core("word of", [self.need(TUPLE_TYPE, 0)]), self.core("either", [self.core("word of", [self.need(TUPLE_SHAPE, word)]), m.number(T_I64, c)])]
        elif op == BINDV:
            table = self.core("load ptr in fixed", [self.offset(self.core("load ptr in fixed", [self.read(b, self.k.ref)]), self.vtable)])
            head = [self.core("word of", [self.place(FN_TYPE)]), self.core("load word in fixed", [self.offset(table, 8 * word)]), self.as_word(b)]
        else:
            name = self.image.funcrefs[word]
            if name not in self.image.places:
                return False
            head = [self.core("word of", [self.place(FN_TYPE)]), self.core("word of", [self.place(FUNCTION + self.image.places[name])]), self.as_word(b) if op == BIND else zero]
        n = 0 if op in [BIND, BINDV] else c
        if op != NEWTUP:
            head += [m.number(T_I64, n), zero, zero, zero, zero]  # (wraps, attrs, typed; not loose)
        start = 8 * len(head)
        size = start + 8 * n
        self.may_make(slow)
        p = self.cell(self.class_of(size), size, slow)
        self.put_made(head + [zero] * (size // 8 - len(head)), p, 0)
        for i in range(n):
            if self.get(b + i) != K_NONE:
                self.write(self.have(b + i), self.regs[b + i], self.known[pc][b + i], self.offset(p, start + 8 * i))
        done = [m.go(-1, [p])]
        self.by_vm_else(pc, slow, done)
        self.dirty |= 1 << a
        self.env[a] = m.enter([e for e in done if e >= 0], [self.k.ref], 1)[0]
        return True

    def known_native(self, pc: int) -> bool:
        """One whose arguments say already what it does."""
        name = self.image.natives[self.f.code[pc + 1]]
        a = self.f.code[pc] >> 8 & 255
        m = self.b
        if name == "random.word":
            self.env[a] = self.runtime(f"vm {Q_RANDOM}", [], [], [T_I64], ["writes(vm)"])
            return True
        if self.f.code[pc] >> 16 & 255 == 0:
            return False
        t = self.get(a)
        if name == "int.bit_length" and t <= K_INT:
            self.fails()
            out = self.runtime(f"vm {Q_BITS}", [self.have(a)], [T_I64], [T_I64], [])
            self.guard(self.core("none of", [out, m.number(T_I64, 1)]))
            self.env[a] = out
            return True
        if name == "fixed.op":
            return self.fixed(pc)
        if name in ["range_count", "range_last"] and max(t, self.get(a + 1)) <= K_INT:
            return self.of_range(a, name == "range_last")
        if name == "math.sqrt" and t == K_FLOAT:
            self.fails()
            self.guard(self.core("fcmp lt", [self.have(a), m.real(T_F64, 0.0)]))
            self.env[a] = self.core("fsqrt", [self.have(a)])
            return True
        if name == "type.ref" and t == K_SMALL:
            x = m.find(self.have(a))
            if m.what[x] != INT:
                return False
            self.env[a] = self.need(TYPE_OF, m.num[x] // 2 & 0xFFFFFFFF)
            return True
        no: list[int] = []
        slow: list[int] = []
        if name == "object.field_set" and self.plain_class(a) and m.what[m.find(self.have(a + 1))] == INT:
            self.fails()
            self.env[a] = self.core("not", [self.unset(self.read(a, self.k.ref), m.num[m.find(self.have(a + 1))] // 2), m.number(T_I8, 0)])
            return True
        if name == "free_var" and t in [K_SMALL, K_BOOL]:  # (a variable that is set)
            far, on = m.branch(self.core("not", [self.have(a), m.number(T_I8, 0)]) if t == K_BOOL else self.core("none of", [self.have(a), m.number(T_I64, 0)]), -1, no, -1, no)
        elif name == "len_result" and t <= K_INT:  # (a small one that is not negative)
            x = self.have(a)
            far, on = m.branch(self.core("is set", [self.core("and", [x, m.number(T_I64, 1 - (1 << 63))]), m.number(T_I64, 0)]), -1, no, -1, no)
            m.enter([on], no, 0)
            done = [m.go(-1, [x])]
            m.enter([far], no, 0)
            self.do(pc)
            self.dirty |= 1 << a
            done.append(m.go(-1, [self.core("load word in vm", [self.offset(self.file, 8 * a)])]))
            self.env[a] = m.enter([e for e in done if e >= 0], [T_I64], 1)[0]
            return True
        elif name == "list.own" and self.list_kind(a) >= 0:  # (no copy, by its type)
            kind = self.core("word of", [self.need(MADE_LIST, self.list_kind(a))])
            far, on = m.branch(self.core("is set", [self.core("load word", [self.read(a, self.k.ref)]), kind]), -1, no, -1, no)
        else:
            return False
        slow.append(far)
        m.enter([on] if on >= 0 else no, no, 0)
        ways = [m.go(-1, no)]
        self.by_vm_else(pc, slow, ways)
        m.enter([e for e in ways if e >= 0], no, 0)
        return True

    def of_range(self, a: int, last: bool) -> bool:
        """reversed(range(x, y, 1)): its first value, x - 1 if it has none; or how many it has."""
        m = self.b
        x, y, step = self.have(a), self.have(a + 1), m.find(self.have(a + 2))
        if m.what[step] != INT or m.num[step] != 2:
            return False
        self.fails()
        for r, v in [(a, x), (a + 1, y)]:
            if self.get(r) == K_INT:
                self.tested("py::int::large", [v])
        below = self.core("not below", [x, y])
        if last:
            self.guard(self.core("none of", [x, m.number(T_I64, -(1 << 63))]))
            self.env[a] = self.core("sub", [self.core("select", [below, x, y]), m.number(T_I64, 2)])
        else:
            n = self.tested("py::int::fast_sub", [y, x])[0]
            self.env[a] = self.core("select", [below, m.number(T_I64, 0), n])
        return True

    def fixed(self, pc: int) -> bool:
        """An operation of ints of 8, 16 or 32 bits that wraps: + - * & | ^ << >>, or the wrapping alone."""
        m = self.b
        a = self.f.code[pc] >> 8 & 255
        code = m.find(self.have(a + 2))
        if m.what[code] != INT or self.get(a) > K_INT or self.get(a + 1) > K_INT:
            return False
        what, width = m.num[code] // 2 >> 4, m.num[code] // 2 & 15
        by = m.find(self.have(a + 1))
        bits = 8 << (width & 3)
        shift = what in [8, 9]
        if width in [3, 7] or what not in [0, 1, 2, 5, 6, 7, 8, 9, 11] or shift and m.what[by] == INT and not 0 <= m.num[by] < 2 * bits:
            return False
        self.fails()
        x, y = self.have(a), self.have(a + 1)
        for r, v in [(a, x), (a + 1, y)]:
            if self.get(r) == K_INT and not (r > a and what == 11):
                self.tested("py::int::large", [v])
        one = m.number(T_I64, 1)
        x = self.core("ashr", [x, one])
        if what == 9:
            x = self.wrapped(x, bits, width < 4)
        if shift:
            if m.what[by] != INT:
                self.guard(self.core("not under", [y, m.number(T_I64, 2 * bits)]))
            x = self.core("shl" if what == 8 else "ashr", [x, self.core("ashr", [y, one])])
        elif what != 11:
            x = self.core(["add", "sub", "mul", "", "", "and", "either", "xor"][what], [x, self.core("ashr", [y, one])])
        self.env[a] = self.core("shl", [self.wrapped(x, bits, width < 4), one])
        return True

    def wrapped(self, x: int, bits: int, signed: bool) -> int:
        """The low bits of a number."""
        n = self.b.number(T_I64, 64 - bits)
        return self.core("ashr", [self.core("shl", [x, n]), n]) if signed else self.core("and", [x, self.b.number(T_I64, (1 << bits) - 1)])

    def type_as_any(self, r: int) -> int:
        """The object that dynamic code has for the type in register r, if that is known; or -1."""
        m = self.b
        x = m.find(self.have(r))
        if m.what[x] != SYM or not m.symbols[m.num[x]].startswith("vm "):
            return -1
        n = int(m.symbols[m.num[x]][3:])
        return self.need(TYPE_AS_ANY, n & 0xFFFFFFFF) if n >= MADE and n - MADE >> 40 == TYPE_OF else -1

    def by_vm_else(self, pc: int, slow: list[int], done: list[int]) -> None:
        """What the code could not do itself the VM does."""
        _, a, _, _ = self.parts(pc)
        no: list[int] = []
        self.b.enter([e for e in slow if e >= 0], no, 0)
        self.do(pc)
        if self.f.code[pc] & 255 == CALLN:
            done.append(self.b.go(-1, no))
        else:
            done.append(self.b.go(-1, [self.core("load ref in vm", [self.offset(self.file, 8 * a)])]))

    def fills(self, pc: int) -> bool:
        """`[x] * n`, for a list that was just made, of an n that is known."""
        if self.image.natives[self.f.code[pc + 1]] != "list.fill":
            return False
        a = self.f.code[pc] >> 8 & 255
        m = self.b
        t = self.type_of(a)
        kind = t[2] if t[0] == im.LIST else -1
        if kind not in [0, 1, 2, 4] or self.get(a + 2) != K_SMALL:
            return False
        n = m.find(self.have(a + 2))
        if m.what[n] != INT or not 0 < m.num[n] // 2 <= MOST_ITEMS:
            return False
        slow: list[int] = []
        no: list[int] = []
        count = m.num[n] // 2
        words = self.item_words([a + 1], kind) * count
        self.may_make(slow)
        self.new_items(self.read(a, self.k.ref), words, slow)
        done = [m.go(-1, no)]
        m.enter([e for e in slow if e >= 0], no, 0)
        self.quick(pc)
        done.append(m.go(-1, no))
        m.enter([e for e in done if e >= 0], no, 0)
        return True

    def of_classes(self, pc: int) -> bool:
        """Whether an EQT is of objects of classes of the program's, or None."""
        t = self.image.types[self.f.code[pc + 1] & 0x3FFFFFFF]
        if t[0] == im.OPT:
            t = self.image.types[t[1]]
        return t[0] == im.CLASS

    def compared_objects(self, pc: int, slow: list[int], turned: bool) -> list[int]:
        """Objects of types that were met here, which are equal to themselves alone, and None: the ways on with the answer."""
        m = self.b
        _, _, b, c = self.parts(pc)
        no: list[int] = []
        x, y = self.as_word(b), self.as_word(c)
        for w in [x, y]:
            none, on = m.branch(self.core("none of", [w, m.number(T_I64, 0)]), -1, no, -1, no)
            if on >= 0:
                m.enter([on], no, 0)
                of = self.core("load word", [w])
                good, other = m.branch(self.core("none of", [of, self.core("load word", [self.place(CELL + pc)])]), -1, no, -1, no)
                m.enter([other], no, 0)
                second, far = m.branch(self.core("none of", [of, self.core("load word", [self.offset(self.place(CELL + pc), 8)])]), -1, no, -1, no)
                slow.append(far)
                m.enter([e for e in [none, good, second] if e >= 0], no, 0)
            else:  # (it is None, as is known here)
                m.enter([none], no, 0)
        return [m.go(-1, [self.core("is set" if turned else "none of", [x, y])])]

    def compared_texts(self, pc: int, slow: list[int], turned: bool) -> list[int]:
        """Two strs of at most 8 bytes, or of different lengths: the ways on with the answer. `slow` gets the ways for all else."""
        m = self.b
        _, _, b, c = self.parts(pc)
        no: list[int] = []
        words: list[int] = []
        for r in [b, c]:
            x = self.as_word(r)
            words.append(x)
            if self.get(r) != K_STR:
                far, on = m.branch(self.no_object(x), -1, no, -1, no)
                slow.append(far)
                m.enter([on] if on >= 0 else [], no, 0)
                if m.here < 0:
                    return []
                far, on = m.branch(self.core("is set", [self.core("load word", [x]), self.core("word of", [self.place(TEXT)])]), -1, no, -1, no)
                slow.append(far)
                m.enter([on], no, 0)
        x, y = words
        size = self.core("shl", [self.core("load word", [self.offset(x, 8)]), m.number(T_I64, 2)])
        other = self.core("shl", [self.core("load word", [self.offset(y, 8)]), m.number(T_I64, 2)])
        differ, on = m.branch(self.core("is set", [size, other]), -1, [m.number(T_I8, 1 if turned else 0)], -1, no)
        m.enter([on], no, 0)
        far, on = m.branch(self.core("not under", [self.core("add", [size, m.number(T_I64, -4)]), m.number(T_I64, 32)]), -1, no, -1, no)
        slow.append(far)
        m.enter([on], no, 0)
        # (the text is the fourth word on, with room for a whole word)
        apart = self.core("xor", [self.core("load word", [self.offset(x, 24)]), self.core("load word", [self.offset(y, 24)])])
        apart = self.core("shl", [apart, self.core("sub", [m.number(T_I64, 64), self.core("add", [size, size])])])
        return [differ, m.go(-1, [self.core("is set" if turned else "none of", [apart, m.number(T_I64, 0)])])]

    def open_any(self, pc: int) -> None:
        """The object itself, if its type is the one that was met here first; else the VM looks. If all had one type the code asks for that alone."""
        m = self.b
        _, a, b, _ = self.parts(pc)
        x = self.have(b)
        t = self.seen_words.get(MET + pc, 0)
        if t:
            self.fails()
            self.guard(self.no_object(x))
            self.guard(self.core("is set", [self.core("load word in fixed", [x]), m.number(T_I64, t)]))
            self.env[a] = x
            return
        no: list[int] = []
        slow: list[int] = []
        far, on = m.branch(self.no_object(x), -1, no, -1, no)
        slow.append(far)
        m.enter([on], no, 0)
        same = self.core("none of", [self.core("load word", [x]), self.core("load word", [self.place(CELL + pc)])])
        on, far = m.branch(same, -1, no, -1, no)
        slow.append(far)
        m.enter([on], no, 0)
        ways = [m.go(-1, [x])]
        m.enter(slow, no, 0)
        self.core("store word in vm", [x, self.offset(self.file, 8 * b)])
        self.dirty |= 1 << a | 1 << b
        file, word, func = self.where(pc)
        raised = self.runtime(f"vm {UNBOXES}", [file, word, func, self.place(CELL + pc)], [T_PTR, T_PTR, T_PTR, T_PTR], [T_I64], ["raises", "writes(vm)"])
        self.raises_if(pc, raised)
        ways.append(m.go(-1, [self.core("load word in vm", [self.offset(self.file, 8 * a)])]))
        self.env[a] = m.enter([e for e in ways if e >= 0], [T_I64], 1)[0]

    def where(self, pc: int) -> list[int]:
        """An instruction as the VM's functions want it: its function's registers, its word and the function."""
        regions = self.open_at(pc)
        inner, base, shift = ITSELF, 0, 0
        if regions:
            x = self.f.regions[regions[-1]]
            inner, base, shift = x.function, x.start, x.shift
        return [self.offset(self.file, 8 * shift), self.place(WORD + (inner << 20) + pc - base), self.place(FUNCTION + inner)]

    def raises_if(self, pc: int, raised: int) -> None:
        way = self.leaves(pc, self.regs, False)
        way.raises = way.throws = True
        _, on = self.b.branch(self.core("set", [raised, self.b.number(T_I64, 0)]), way.block, [], -1, [])
        self.b.enter([on] if on >= 0 else [], [], 0)

    def nothing_of(self, m: int) -> int:
        return self.b.real(T_F64, 0.0) if m == T_F64 else self.b.number(m, 0)

    def call_unit(self, pc: int) -> None:
        """A call of another function's unit, or of this one's."""
        m = self.b
        a = self.f.code[pc] >> 8 & 255
        f = self.called_by(pc)
        form = self.form(f)
        if f.code[0] & 255 == GEN:
            self.makes_gen(pc, f)
            return
        self.calls = True
        types = [T_PTR, T_PTR] + [self.passed(t) for t in form]
        args = [self.nothing_of(self.passed(form[i])) if self.get(a + i) == K_NONE else self.stored(a + i, form[i]) for i in range(len(form))]
        method = self.f.code[pc] & 255 == CALLV
        itself = self.whole and f.name == self.f.name and not method
        name = m.name
        unit = -1
        absent: list[int] = []
        result = self.k.at(f.result)
        gives = [T_I64] if result == K_NONE else [self.passed(result), T_I64]
        ways: list[int] = []
        if method:
            # (a few classes: by the object's type, which is known sooner than the function that its table leads to)
            no: list[int] = []
            t = self.core("load word in fixed", [self.have(a)])
            for number, name in self.inliner.told_apart(self.type_of(a), self.f.code[pc + 1]):
                to_ = self.image.functions[name]
                if to_.code[0] & 255 == GEN or name not in self.forms or self.form_number(to_) != self.form_number(f):
                    continue
                other, on = m.branch(self.core("is set", [t, self.core("word of", [self.need(MADE_TYPE, number)])]), -1, no, -1, no)
                m.enter([on] if on >= 0 else no, no, 0)
                body = [i for n, i in self.f.cases.get(pc, []) if n == number]
                if body:
                    after, self.regs_after = self.regs_after, self.for_case(self.f.regions[body[0]].start, self.regs)
                    self.go(self.f.regions[body[0]].start)
                    self.regs_after = after
                    m.enter([other] if other >= 0 else no, no, 0)
                    continue
                at = self.image.places[name]
                absent.append(self.unless(self.core("load word", [self.place(UNIT + at)]), self.core("word of", [self.place(FUNCTION + at)])))
                got = self.runtime(f"*vm {UNIT + at}", self.places(pc, a) + args, types, gives)
                ways.append(m.go(-1, [got + i for i in range(len(gives))]))
                m.enter([other] if other >= 0 else no, no, 0)
            table = self.core("load ptr in fixed", [self.offset(self.core("load ptr in fixed", [self.have(a)]), self.vtable)])
            to = self.core("load ptr in fixed", [self.offset(table, 8 * self.f.code[pc + 1])])
            unit = self.core("load word", [self.offset(to, self.unit_at)])
            absent.append(self.unless(unit, self.core("word of", [to])))
            self.guard(self.core("is set", [self.core("load word", [self.offset(to, self.unit_at + 16)]), m.number(T_I64, self.form_number(f))]))
            name = "@"
        elif not itself:
            number = self.image.places[f.name]
            name = f"*vm {UNIT + number}"
            absent.append(self.unless(self.core("load word", [self.place(UNIT + number)]), self.core("word of", [self.place(FUNCTION + number)])))
        if method:
            out = self.runtime(name, [unit] + self.places(pc, a) + args, [T_I64] + types, gives)
            if ways:
                ways.append(m.go(-1, [out + i for i in range(len(gives))]))
                out = m.enter([e for e in ways if e >= 0], gives, len(gives))[0]
        else:
            out = self.runtime(name, self.places(pc, a) + args, types, gives)
        self.after_call(pc, a, a, 0, out, result, absent)

    def places(self, pc: int, window: int) -> list[int]:
        """Where the registers and the frame of a function begin that is called: worked out where the call is."""
        return [self.offset(self.file, 8 * window), self.offset(self.frame, FRAME * (len(self.open_at(pc)) + 1))]

    def makes_gen(self, pc: int, f: Func) -> None:
        """A call of a generator function: the VM makes the generator, with the arguments that its registers get."""
        a = self.f.code[pc] >> 8 & 255
        if self.f.code[pc] & 255 == CALLV:
            table = self.core("load ptr in fixed", [self.offset(self.core("load ptr in fixed", [self.have(a)]), self.vtable)])
            to = self.core("load word in fixed", [self.offset(table, 8 * self.f.code[pc + 1])])
        else:
            to = self.core("word of", [self.place(FUNCTION + self.image.places[f.name])])
        self.hand_over(pc)
        said = self.asks_vm(pc, to)
        way = self.leaves(pc, self.regs, False)
        _, on = self.b.branch(self.core("none of", [said, self.b.number(T_I64, 2)]), way.block, [], -1, [])
        self.b.enter([on] if on >= 0 else [], [], 0)
        self.raises_if(pc, said)
        self.dirty |= 1 << a
        self.env[a] = self.core("load ref in vm", [self.offset(self.file, 8 * a)])

    def unless(self, unit: int, to: int) -> int:
        """Goes on if there is a unit; the way for where there is none, with the function."""
        m = self.b
        no: list[int] = []
        absent, on = m.branch(self.core("none of", [unit, m.number(T_I64, 0)]), -1, [to], -1, no)
        m.enter([on] if on >= 0 else no, no, 0)
        return absent

    def asks_vm(self, pc: int, to: int) -> int:
        frame = self.offset(self.frame, FRAME * (len(self.open_at(pc)) + 1))
        return self.runtime(f"vm {OUTSIDE}", [*self.where(pc), frame, self.place(THIS), to], [T_PTR, T_PTR, T_PTR, T_PTR, T_PTR, T_I64], [T_I64])

    def outside(self, pc: int, a: int, result: int) -> list[int]:
        """The VM makes a call, of the function that is the parameter here, and comes back: its results, a status of 0 last. But if the function
        may have a unit soon, or the VM is under way in itself too often, the unit is left before the call."""
        m = self.b
        to = m.enter(self.cold, [T_I64], 1)[0]
        self.hand_over(pc)
        said = self.asks_vm(pc, to)
        way = self.leaves(pc, self.regs, False)
        way.absent = to
        no: list[int] = []
        _, on = m.branch(self.core("none of", [said, m.number(T_I64, 2)]), way.block, no, -1, no)
        m.enter([on] if on >= 0 else no, no, 0)
        self.raises_if(pc, said)
        self.dirty |= 1 << a
        return ([] if result == K_NONE else [self.load(a, result)]) + [m.number(T_I64, 0)]

    def after_call(self, pc: int, a: int, window: int, mode: int, out: int, result: int, absent: list[int]) -> None:
        """Behind a call, whose results are from `out` on, a status last. The function's registers are from `window` on, and what it left there
        is its own. `absent`: the ways to where the VM makes the call."""
        m = self.b
        status = out + (0 if result == K_NONE else 1)
        self.cold = [e for e in absent if e >= 0]
        if mode:
            nothing: list[int] = []
            other, on = m.branch(self.core("none of", [status, m.number(T_I64, OTHER)]), -1, [self.other], -1, nothing)
            if other >= 0:
                self.cold.append(other)
            m.enter([on] if on >= 0 else nothing, nothing, 0)
        if self.cold:
            types = ([] if result == K_NONE else [self.passed(result)]) + [T_I64]
            ways = [m.go(-1, [out + i for i in range(len(types))])]
            ways.append(m.go(-1, self.outside(pc, a, result)))
            ways += self.done_here
            self.done_here = []
            both = m.enter([e for e in ways if e >= 0], types, len(types))
            out, status = both[0], both[-1]
        way = self.leaves(pc, self.regs, False)
        for r in [*range(window, len(way.env)), a]:
            self.dirty |= 1 << r
            if mode != OPER or r >= window or r not in [self.parts(pc)[2], self.parts(pc)[3]]:  # (the operands are asked again if the method says NotImplemented)
                way.env[r] = -1
                way.kinds[r] = UNSET
        way.status, way.window, way.mode = status, window, mode
        no: list[int] = []
        _, on = m.branch(self.core("set", [status, m.number(T_I64, 0)]), way.block, no, -1, no)
        m.enter([on] if on >= 0 else no, no, 0)
        if mode == OPER:
            out = self.accepted(pc, out)
        if result == K_NONE:
            self.env[a] = -1
        elif result == K_ANY:
            self.behind(pc, a, out, window)
            self.env[a] = self.recorded_as(pc, out, self.regs_after[a])
        else:
            self.env[a] = out

    def accepted(self, pc: int, x: int) -> int:
        """What an operator's method gave; where that is NotImplemented, what the VM makes of the operation without it."""
        m = self.b
        no: list[int] = []
        number, on = m.branch(self.no_object(x), -1, [x], -1, no)
        m.enter([on] if on >= 0 else no, no, 0)
        far, good = m.branch(self.core("none of", [self.core("load word in fixed", [x]), self.core("word of", [self.need(BOX_TYPE, 0)])]), -1, no, -1, [x])
        m.enter([far] if far >= 0 else no, no, 0)
        self.hand_over(pc)
        self.core("store word in vm", [x, self.offset(self.file, 8 * self.above(pc))])
        self.raises_if(pc, self.asks_vm(pc, m.number(T_I64, 1)))
        a = self.f.code[pc] >> 8 & 255
        self.dirty |= 1 << a
        last = m.go(-1, [self.core("load word in vm", [self.offset(self.file, 8 * a)])])
        return m.enter([e for e in [number, good, last] if e >= 0], [T_I64], 1)[0]

    def call_value(self, pc: int) -> None:
        """CALLF: a call of a function value's unit, if it takes its arguments as the one did that was met here."""
        m = self.b
        a = self.f.code[pc] >> 8 & 255
        form = self.value_form(pc)
        result = form.pop()
        self.calls = True
        o = self.have(a)
        to = self.core("load word", [self.offset(o, 8)])
        self.guard(self.core("is set", [self.core("load word", [self.offset(o, 16)]), m.number(T_I64, 0)]))  # (a bound method's object)
        args = [self.nothing_of(self.passed(form[i])) if self.get(a + 1 + i) == K_NONE else self.stored(a + 1 + i, form[i]) for i in range(len(form))]
        unit = self.core("load word", [self.offset(to, self.unit_at)])
        absent = [self.unless(unit, to)]
        self.guard(self.core("is set", [self.core("load word", [self.offset(to, self.unit_at + 16)]), m.number(T_I64, self.seen_words[pc])]))
        self.closes(o, a + 1)
        places = [self.offset(self.file, 8 * a + 8), self.offset(self.frame, FRAME * (len(self.open_at(pc)) + 1))]
        gives = [T_I64] if result == K_NONE else [self.passed(result), T_I64]
        out = self.runtime("@", [unit] + places + args, [T_I64, T_PTR, T_PTR] + [self.passed(t) for t in form], gives)
        self.after_call(pc, a, a + 1, 0, out, result, absent)

    def closes(self, o: int, window: int) -> None:
        """What a function value holds of the function around it goes behind its arguments, whose registers are from `window` on."""
        m = self.b
        no: list[int] = []
        n = self.core("and", [self.core("load word", [self.offset(o, 24)]), m.number(T_I64, 0xFFFFFFFF)])
        holds, on = m.branch(self.core("set", [n, m.number(T_I64, 0)]), -1, no, -1, no)
        m.enter([holds], no, 0)
        first, args = self.offset(self.file, 8 * window), self.parts(self.pc)[2] if self.f.code[self.pc] & 255 == CALLF else self.parts(self.pc)[3] - 1
        ways = [on]
        for i in range(3):
            if i:
                more, on = m.branch(self.core("above", [n, m.number(T_I64, i)]), -1, no, -1, no)
                ways.append(on)
                m.enter([more], no, 0)
            self.core("store word in vm", [self.core("load word", [self.offset(o, FN_SIZE + 8 * i)]), self.offset(first, 8 * (args + i))])
        more, on = m.branch(self.core("above", [n, m.number(T_I64, 3)]), -1, no, -1, no)
        ways.append(on)
        m.enter([more], no, 0)
        self.runtime(f"vm {CLOSED}", [first, o], [T_PTR, T_I64], [], ["writes(vm)"])
        ways.append(m.go(-1, no))
        m.enter(ways, no, 0)

    def meets_value(self, pc: int) -> None:
        """A CALLF of which nothing is known: how the function's unit takes its arguments is recorded, and it is left."""
        m = self.b
        to = self.core("load word", [self.offset(self.have(self.f.code[pc] >> 8 & 255), 8)])
        self.leaves_absent(pc, self.core("load word", [self.offset(to, self.unit_at)]), to)
        if len(self.recorded) < MOST_SEEN and pc not in self.recorded:
            self.recorded.append(pc)
        if pc in self.recorded:  # (another version of the block may have had it first)
            self.core("store word in vm", [self.core("load word", [self.offset(to, self.unit_at + 16)]), self.place(SEEN + self.recorded.index(pc))])
        assert m.here >= 0

    def call_any(self, pc: int) -> None:
        """A method of an Any's, or an Any that is a function, called with Anys: the function is found by the object's type, which the cell
        keeps, and has a unit for such calls."""
        m = self.b
        op, a, b, c = self.parts(pc)
        operates = op == DYN2 or self.operates(pc)  # (an operator's method or __call__, found by the object's type too)
        method = op == DYN and self.f.code[pc + 1] & 255 == D_METHOD or operates
        self.calls = True
        no: list[int] = []
        slow: list[int] = []
        args = [self.stored(r, K_ANY) if self.get(r) != K_NONE else m.number(T_I64, 0) for r in ([b, c] if op == DYN2 else [b + i for i in range(c)])]
        x = args[0]
        left, on = m.branch(self.no_object(x), -1, no, -1, no)
        others: list[int] = []  # the ways of an operation whose first operand may be no object of the program's: the VM does it
        (others if op == DYN2 and self.get(b) == K_ANY else slow).append(left)
        m.enter([on], no, 0)
        key = self.core("load word", [x])
        name = str(self.image.constants[(self.f.code[pc + 1] >> 8) - 1]) if method and not operates else ""
        self.done_here = []
        if name == "add" and c == 2 and self.header == 16:  # (a set of the VM's own)
            left, on = m.branch(self.core("is set", [key, self.core("word of", [self.place(Q_SET)])]), -1, no, -1, no)
            m.enter([on] if on >= 0 else no, no, 0)
            done, other = m.branch(self.core("is set", [self.runtime(f"vm {Q_SET_ADD}", [x, args[1]], [T_I64, T_I64], [T_I64]), m.number(T_I64, 0)]), -1, [m.number(T_I64, 0), m.number(T_I64, 0)], -1, no)
            self.done_here.append(done)
            slow.append(other)
            m.enter([left] if left >= 0 else no, no, 0)
        if op == DYN2 and (self.get(c) == K_ANY or self.k.all[self.get(c)][0] in [im.CLASS, im.OPT]):
            # (an object of another class might be asked first)
            number, on = m.branch(self.no_object(args[1]), -1, no, -1, no)
            m.enter([on] if on >= 0 else no, no, 0)
            left, on = m.branch(self.core("is set", [self.core("load word", [args[1]]), key]), -1, no, -1, no)
            slow.append(left)
            m.enter([e for e in [number, on] if e >= 0], no, 0)
        if pc in self.f.cases:
            self.told_by_type(pc, key, b)
        if not method:
            left, on = m.branch(self.core("is set", [key, self.core("word of", [self.place(FN_TYPE)])]), -1, no, -1, no)
            slow.append(left)
            m.enter([on], no, 0)
            left, on = m.branch(self.core("is set", [self.core("load word", [self.offset(x, 16)]), m.number(T_I64, 0)]), -1, no, -1, no)
            slow.append(left)
            m.enter([on], no, 0)
            key = self.core("load word", [self.offset(x, 8)])
            self.closes(x, b + 1)
            args = args[1:]
        cell, second = self.place(CELL + pc), self.place(CELL + (1 << 29) + pc)
        other, on = m.branch(self.core("is set", [key, self.core("load word", [cell])]), -1, no, -1, no)
        m.enter([on], no, 0)
        met = [m.go(-1, [self.core("word of", [cell])])]
        m.enter([other], no, 0)
        left, on = m.branch(self.core("is set", [key, self.core("load word", [second])]), -1, no, -1, no)
        slow.append(left)
        m.enter([on], no, 0)
        met.append(m.go(-1, [self.core("word of", [second])]))
        known = m.enter(met, [T_I64], 1)[0]
        left, on = m.branch(self.core("is set", [self.core("load word", [self.offset(known, 16)]), self.core("load word", [self.place(EPOCH)])]), -1, no, -1, no)
        slow.append(left)
        m.enter([on], no, 0)
        ways = [m.go(-1, [self.core("load word", [self.offset(known, 8)])])]
        m.enter(slow, no, 0)
        if name in METHODS and c <= 2:
            out = self.runtime(f"vm {Q_METHOD}", [x, args[1] if c > 1 else m.number(T_I64, 0), m.number(T_I64, METHODS[name] + (256 if c > 1 else 0))], [T_I64, T_I64, T_I64], [T_I64, T_I64])
            on, left = m.branch(self.core("is set", [out + 1, m.number(T_I64, 0)]), -1, [out, m.number(T_I64, 0)], -1, no)
            self.done_here.append(on)
            m.enter([left] if left >= 0 else no, no, 0)
        self.hand_over(pc)
        found = self.runtime(f"vm {OBJECT_TARGET if operates else TARGET}", [*self.where(pc), cell, second], [T_PTR, T_PTR, T_PTR, T_PTR, T_PTR], [T_I64], ["raises", "writes(vm)"])
        absent: list[int] = []
        if others:
            left, on = m.branch(self.core("none of", [found, m.number(T_I64, 0)]), -1, no, -1, no)
            others.append(left)
            m.enter([on] if on >= 0 else no, no, 0)
            ways.append(m.go(-1, [found]))
            m.enter([e for e in others if e >= 0], no, 0)
            self.dynamic_slow(pc)
            self.done_here.append(m.go(-1, [self.core("load word in vm", [self.offset(self.file, 8 * a)]), m.number(T_I64, 0)]))
        else:
            absent.append(self.unless(found, m.number(T_I64, 0)))  # (another way than a function's of the program, taking and giving Anys)
            ways.append(m.go(-1, [found]))
        to = m.enter(ways, [T_I64], 1)[0]
        unit = self.core("load word", [self.offset(to, self.unit_at + 24)])
        absent.append(self.unless(unit, to))
        self.other = to
        window = self.above(pc) if op == DYN2 else b if method else b + 1
        places = [self.offset(self.file, 8 * window), self.offset(self.frame, FRAME * (len(self.open_at(pc)) + 1))]
        out = self.runtime("@", [unit] + places + args, [T_I64, T_PTR, T_PTR] + [T_I64] * len(args), [T_I64, T_I64])
        self.after_call(pc, a, window, OPER if op == DYN2 else BOXRET, out, K_ANY, absent)

    def told_by_type(self, pc: int, key: int, b: int) -> None:
        """A method that dynamic code calls by its name: to its body, where the object is of one of the classes that were guessed."""
        m = self.b
        no: list[int] = []
        ways: list[int] = []
        other, on = m.branch(self.core("is set", [self.core("load word", [self.place(EPOCH)]), self.core("word of", [self.need(EPOCH_NOW, 0)])]), -1, no, -1, no)
        ways.append(other)
        m.enter([on] if on >= 0 else no, no, 0)
        after, env = self.regs_after, self.env
        for number, i in self.f.cases[pc]:
            into = self.f.regions[i]
            there = self.for_case(into.start, self.regs)
            if not there:
                continue
            other, on = m.branch(self.core("is set", [key, self.core("word of", [self.need(METHOD_TYPE, (number << 20) + into.function)])]), -1, no, -1, no)
            m.enter([on] if on >= 0 else no, no, 0)
            self.env = list(env)
            for k in range(len(into.params)):
                r = into.operands[k] if into.operands else b + k
                to = into.shift + k
                if k == 0:
                    self.env[to] = self.core("ref of", [env[r]]) if self.get(r) == K_ANY else env[r]
                elif there[to] == K_ANY:
                    self.env[to] = self.stored(r, K_ANY) if self.get(r) != K_NONE else m.number(T_I64, 0)
                else:
                    self.env[to] = env[r]
            self.regs_after = there
            self.go(into.start)
            self.regs_after, self.env = after, env
            m.enter([other] if other >= 0 else no, no, 0)
        ways.append(m.go(-1, no))
        m.enter([e for e in ways if e >= 0], no, 0)

    def behind(self, pc: int, a: int, out: int, window: int) -> None:
        """From here on a guard of this instruction leaves behind it, with an Any as its result: what it did is not done twice. `window`: the
        registers from there on are another function's."""
        way = self.leaves(self.at[pc], self.regs, True)
        for r in range(window, len(way.env)):
            way.env[r], way.kinds[r] = -1, UNSET
        way.env[a], way.kinds[a] = out, K_ANY
        way.last = pc
        self.failed = way

    def leaves_absent(self, pc: int, unit: int, function: int) -> None:
        """Leaves before a call, if the function has no unit."""
        way = self.leaves(pc, self.regs, False)
        way.absent = function
        _, on = self.b.branch(self.core("none of", [unit, self.b.number(T_I64, 0)]), way.block, [], -1, [])
        self.b.enter([on] if on >= 0 else [], [], 0)

    def item_word(self, op: int, first: int) -> str:
        return self.word(op - first) if op >= first else "any"

    def item_type(self, op: int, first: int) -> int:
        """What a list's instruction takes, by its place behind the first that is for one type."""
        return [K_INT, K_FLOAT, K_BOOL, K_OBJECT][op - first] if op >= first else K_ANY

    def offset(self, p: int, n: int) -> int:
        return self.core("ptradd", [p, self.b.number(T_I64, n)])

    def words_list(self, r: int) -> int:
        """A list of Anys: one that typed code has a copy of, or that is another's, has another type."""
        xs = self.tested("py::any::try_ref", [self.have(r)])[0] if self.get(r) == K_ANY else self.read(r, self.k.ref)
        self.guard(self.core("is set", [self.core("load word in fixed", [xs]), self.core("load word in fixed", [self.place(WORDS)])]))
        return xs

    def records(self, p: int, field: int) -> None:
        """That this field is written, in an object whose class records it: the first time the VM does."""
        b = self.b
        no: list[int] = []
        cls = self.core("load ptr in fixed", [p])
        slot = self.core("and", [self.core("load word in fixed", [self.offset(cls, self.set_slot)]), b.number(T_I64, 0xFFFFFFFF)])
        self.guard(self.core("not below", [slot, b.number(T_I64, 1 << 16)]))
        at = self.core("ptradd", [p, self.core("mul", [slot, b.number(T_I64, 8)])])
        w = self.core("load word", [self.offset(at, self.header + 8 * (field // 60))])
        first, on = b.branch(self.core("none of", [self.core("and", [w, b.number(T_I64, 2 << field % 60)]), b.number(T_I64, 0)]), -1, no, -1, no)
        b.enter([first] if first >= 0 else no, no, 0)
        self.runtime(f"vm {RECORDS}", [p, b.number(T_I64, field)], [self.k.ref, T_I64], [])
        b.enter([e for e in [b.go(-1, no), on] if e >= 0], no, 0)

    def unset(self, p: int, field: int) -> int:
        """Whether the object's class does not record its fields' writes, or this field was not written."""
        b = self.b
        cls = self.core("load ptr in fixed", [p])
        slot = self.core("and", [self.core("load word in fixed", [self.offset(cls, self.set_slot)]), b.number(T_I64, 0xFFFFFFFF)])
        self.guard(self.core("not below", [slot, b.number(T_I64, 1 << 16)]))
        at = self.core("ptradd", [p, self.core("mul", [slot, b.number(T_I64, 8)])])
        w = self.core("load word", [self.offset(at, self.header + 8 * (field // 60))])
        return self.core("none of", [self.core("and", [w, b.number(T_I64, 2 << field % 60)]), b.number(T_I64, 0)])

    def loaded_from(self, pc: int, at: int, t: int, gives: int, where: str) -> int:
        """The word at an address, which holds a value of type t."""
        if t == K_NONE:  # (a name that is None alone)
            return -1
        m = self.mir(t)
        if m == T_I8:
            return self.core("set", [self.core("load bool in " + where, [at]), self.b.number(T_I64, 0)])
        x = self.core(f"load {self.word_of(m)} in {where}", [at])
        return self.recorded_as(pc, x, gives) if t == K_ANY else x

    def recorded_as(self, pc: int, x: int, gives: int) -> int:
        """An Any that was just read, as what was met there before; or its word is recorded."""
        if gives == K_SMALL or gives == K_FLOAT:
            return self.tested("py::any::try_int" if gives == K_SMALL else "py::any::try_float", [x])[0]
        if gives == K_BOOL or gives == K_NONE:
            raise Refused("an Any that is taken for no number")
        if pc not in self.seen_words:
            if pc not in self.recorded and len(self.recorded) < MOST_SEEN:
                self.recorded.append(pc)
            if pc in self.recorded:
                # (the VM ends the noting at the places where what was met is of no use, and the code stays: mir.inc, mir_useful)
                m = self.b
                no: list[int] = []
                notes, goes_on = m.branch(self.core("load byte", [self.offset(self.place(NOTES), self.recorded.index(pc))]), -1, no, -1, no)
                m.enter([notes], no, 0)
                m.seldom[m.here] = True
                self.core("store any in vm", [x, self.place(SEEN + self.recorded.index(pc))])
                # (left once enough was met here, for code that records nothing; a number is worth it much sooner)
                way = self.fails()
                number = self.core("above", [x, m.number(T_I64, 0xFFFFFFFFFFFF)])
                by = self.core("select", [number, m.number(T_I64, -64), m.number(T_I64, -1 if self.settles else 0)])
                left = self.core("add", [self.core("load word", [self.place(FAILS)]), by])
                self.core("store word in vm", [left, self.place(FAILS)])
                on, _ = m.branch(self.core("not below", [left, m.number(T_I64, 0)]), -1, no, way.block, no)
                m.enter([on, goes_on], no, 0)
        return x

    def stored(self, r: int, t: int) -> int:
        """What register r holds, as a field or an item of type t gets it."""
        have = self.get(r)
        if t == K_ANY and have not in [K_SMALL, K_INT, K_FLOAT, K_BOOL, K_NONE, K_ANY]:
            if self.mir(have) != self.k.ref:  # (an Enum's member)
                raise Refused("a number made an Any that is none")
            return self.as_word(r)
        if t == K_ANY and have <= K_INT:
            return self.convert(self.tested("py::int::try_short", [self.have(r)])[0], K_SMALL, K_ANY)
        return self.value(r, t)

    def put_word(self, x: int, m: int, at: int, where: str) -> None:
        if m == T_I8:
            x = self.core("select", [x, self.b.number(T_I64, 2), self.b.number(T_I64, 0)])
        self.core(f"store {'word' if m == T_I8 else self.word_of(m)} in {where}", [x, at])

    def shade(self, r: int, x: int) -> None:
        """What register r holds was stored into an object, as x: told to the collector while it marks, if it may be a reference (a large int
        is one too)."""
        if self.get(r) in [K_SMALL, K_FLOAT, K_BOOL, K_NONE]:
            return
        m = self.b
        no: list[int] = []
        marks, on = m.branch(self.core("load byte", [self.place(MARKING)]), -1, no, -1, no)
        m.enter([marks], no, 0)
        self.runtime(f"!vm {SHADE}", [x], [T_I64], [], ["writes(vm)"])
        m.enter([m.go(-1, no), on], no, 0)

    def hand_over(self, pc: int) -> None:
        m = self.b
        some = self.masks[pc]
        for r in range(self.f.nregs):
            if some >> r & 1:
                at = self.offset(self.file, 8 * r)
                if self.get(r) == K_NONE:
                    self.core("store word in vm", [m.number(T_I64, 0), at])
                else:
                    self.write(self.have(r), self.regs[r], self.known[pc][r], at)
        self.dirty |= some

    def do(self, pc: int) -> None:
        """The VM does the instruction, from its own registers, which get what it reads."""
        self.hand_over(pc)
        args = self.where(pc)
        op = self.f.code[pc] & 255
        # (what is another object's stays as it was, but for a list that gets an item; a native is one whose effects are known)
        quiet = self.native(pc).effects if op == CALLN else ["raises"]
        if op == LAPPEND or LAPPENDI <= op <= LAPPENDR or quiet is None or any([w.startswith("writes(") for w in quiet]):
            raised = self.runtime(f"vm {DO}", args, [T_PTR, T_PTR, T_PTR], [T_I64])
        else:
            raised = self.runtime(f"vm {DO_APART}", args, [T_PTR, T_PTR, T_PTR], [T_I64], ["raises", "writes(vm)"])
        self.raises_if(pc, raised)

    def room(self) -> None:
        """Leaves at once if the frames and the registers of the calls that were put in would have none."""
        deepest = 0
        for i in range(len(self.f.regions)):
            deepest = max(deepest, len(self.open_at(self.f.regions[i].start)))
        m = self.b
        end = self.core("word of", [self.offset(self.file, 8 * self.f.nregs)])
        last = self.core("word of", [self.offset(self.frame, FRAME * deepest)])
        for x, y in [(end, self.core("word of", [self.place(REGS_END)])), (last, self.core("load word", [self.place(FRAME_LAST)]))]:
            way = self.leaves(self.pc, self.regs, False)
            _, on = m.branch(self.core("above", [x, y]), way.block, [], -1, [])
            m.enter([on] if on >= 0 else [], [], 0)
        used = self.core("load word", [self.place(REGS_USED)])
        self.core("store word in vm", [self.core("select", [self.core("above", [end, used]), end, used]), self.place(REGS_USED)])

    def open_at(self, pc: int) -> list[int]:
        """The regions that a pc is in, the outermost first."""
        out: list[int] = []
        i = self.f.region(pc) if self.f.regions else -1
        while i >= 0:
            out.append(i)
            i = self.f.regions[i].parent
        out.reverse()
        return out

    def write_frames(self, w: Way) -> int:
        """The frames of the calls that are open where a way out leaves from; the pc in the innermost function."""
        m = self.b
        regions = self.open_at(w.pc)
        if not regions:
            return w.pc
        inner = ITSELF
        base = 0  # where that function's words begin
        fp = self.frame
        shift = 0
        for i in regions:
            x = self.f.regions[i]
            self.core("store word in vm", [self.core("word of", [self.place(WORD + (inner << 20) + x.call + 2 - base)]), self.offset(fp, 8)])
            fp = self.offset(fp, FRAME)
            words = [(0, self.core("word of", [self.place(FUNCTION + x.function)])), (16, self.core("word of", [self.offset(self.file, 8 * x.shift)]))]
            words += [(24, m.number(T_I64, x.into - shift | (OPER if x.operands else BOXRET if x.boxed else 0))), (32, m.number(T_I64, 0)), (40, m.number(T_I64, 0))]
            for at, value in words:
                self.core("store word in vm", [value, self.offset(fp, at)])
            inner, base, shift = x.function, x.start, x.shift
        if self.whole or w.status >= 0 or w.absent >= 0:
            return w.pc - base  # (mir_left counts them)
        # (an int of 32 bits; what is behind it stays as it is)
        at = self.place(NFRAMES)
        self.core("store word in vm", [self.core("add", [self.core("load word", [at]), m.number(T_I64, len(regions))]), at])
        return w.pc - base

    def clear_window(self, w: Way) -> None:
        """0 in the registers of the open calls' windows that no way writes: the collector reads some by their type."""
        regions = self.open_at(w.pc)
        if not regions:
            return
        written = [r for r, _ in self.twins.get(w.pc, [])]
        x = self.f.regions[regions[-1]]
        for r in range(self.f.regions[regions[0]].shift, x.shift + x.nregs):
            if (w.env[r] < 0 or not self.live[w.pc] >> r & 1) and r not in written:
                self.core("store word in vm", [self.b.number(T_I64, 0), self.offset(self.file, 8 * r)])

    def as_word(self, r: int, raw: bool = False) -> int:
        """What the VM's register r would hold, of a None, an Any or an object. `raw`: only whether it is None is wanted."""
        t = self.get(r)
        if not raw and self.known[self.pc] and self.known[self.pc][r] == K_ANY and self.is_tuple(t):
            return self.boxed_tuple(self.have(r), t)
        if t == K_NONE:
            return self.b.number(T_I64, 0)
        return self.have(r) if t == K_ANY else self.core("word of", [self.have(r)])

    def poll(self, pc: int) -> None:
        """At a loop's head: leaves where the VM has something to do, and lets the collector take a step that is due."""
        way = self.leaves(pc, self.regs, False)
        _, on = self.b.branch(self.core("load byte", [self.place(INTERRUPT)]), way.block, [], -1, [])
        self.b.enter([on] if on >= 0 else [], [], 0)
        self.collects()

    def collects(self) -> None:
        m = self.b
        no: list[int] = []
        due, on = m.branch(self.core("not below", [self.core("load word", [self.place(TO_STEP)]), m.number(T_I64, 0)]), -1, no, -1, no)
        m.enter([due] if due >= 0 else no, no, 0)
        # (where its registers end: what the VM has above is of calls that returned, and keeps nothing)
        self.runtime(f"!vm {Q_STEP}", [self.core("word of", [self.offset(self.file, 8 * len(self.env))])], [T_I64], [], ["writes(vm)"])
        m.enter([e for e in [m.go(-1, no), on] if e >= 0], no, 0)

    def load(self, r: int, t: int, where: int = -1) -> int:
        """What VM register r holds, of type t. `where`: the registers, if not the VM's own."""
        at = self.core("ptradd", [self.file if where < 0 else where, self.b.number(T_I64, 8 * r)])
        if t == K_FLOAT:
            return self.core("load float", [at])
        x = self.core("load word", [at])
        return self.core("set", [x, self.b.number(T_I64, 0)]) if t == K_BOOL else x

    def begin(self, first: list[int]) -> None:
        """Reads the registers, and tests what is taken for granted of them."""
        self.regs = [UNSET] * len(first)
        self.env = [-1] * len(first)
        self.pc = self.entry
        if self.f.regions:
            self.room()
        if any([self.window(pc) >= 0 for s in self.starts if self.body[s] for pc in self.block(s)]):
            self.limit()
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

    def begin_whole(self, first: list[int]) -> None:
        """The function is entered: its parameters are the unit's. Whether there is room for more frames is asked here, and what the VM wants."""
        m = self.b
        self.pc = 0
        form = self.form(self.f)
        self.regs = [UNSET] * len(first)
        self.env = [-1] * len(first)
        for r in range(len(first)):
            if r < len(form):
                self.regs[r], self.env[r] = form[r], m.params[2 + r]
            elif first[r] != UNSET:
                self.regs[r] = first[r]
                self.env[r] = self.load(r, first[r]) if r < len(form) + self.catches else self.nothing_of(self.passed(first[r]))
        deepest = max([0] + [len(self.open_at(x.start)) for x in self.f.regions])
        way = self.leaves(0, self.regs, False)
        ask = [self.core("load byte", [self.place(INTERRUPT)]), -1, -1]
        for k in range(len(ask)):
            if k == 1:
                self.collects()
                continue
            if k == 2:
                last = self.core("word of", [self.offset(self.frame, FRAME * deepest)])
                ask[k] = self.core("not under", [last, self.core("load word", [self.place(UNIT_LAST)])])
            _, on = m.branch(ask[k], way.block, [], -1, [])
            m.enter([on] if on >= 0 else [], [], 0)
        self.failed = self.leaves(0, self.regs, True)
        now = list(self.regs)
        for r in range(len(first)):
            t = first[r]
            if t == UNSET or r >= len(form):
                continue
            if form[r] == K_ANY and t <= K_FLOAT:
                self.env[r] = self.tested("py::any::try_int" if t == K_SMALL else "py::any::try_float", [self.env[r]])[0]
            elif form[r] == K_INT and t == K_SMALL:
                self.tested("py::int::large", [self.env[r]])
            now[r] = t
        self.regs = now

    def limit(self) -> None:
        """The last frame that units under way may reach: the VM's, or as many further as the native stack is sure to hold."""
        far = self.core("word of", [self.offset(self.frame, FRAME * NESTED)])
        last = self.core("load word", [self.place(FRAME_LAST)])
        self.core("store word in vm", [self.core("select", [self.core("above", [last, far]), far, last]), self.place(UNIT_LAST)])

    def way_in(self) -> Flat:
        """What the VM enters: it takes the arguments from its registers, and puts the result there."""
        unit = self.b
        form = self.form(self.f)
        m = Flat(self.kit, unit.name + " entry")
        self.b = m
        m.start(m.block([]))
        self.file, self.frame = m.fresh(T_PTR), m.fresh(T_PTR)
        m.params = [self.file, self.frame]
        m.results = [T_I64]
        no: list[int] = []
        # (room for the registers of all that may be under way)
        end = self.core("word of", [self.offset(self.file, 8 * MOST * (NESTED + 2))])
        full, on = m.branch(self.core("above", [end, self.core("word of", [self.place(REGS_END)])]), -1, no, -1, no)
        m.enter([on], no, 0)
        self.limit()
        args = [self.file, self.frame] + [self.load(r, form[r]) for r in range(len(form))]
        gives = [T_I64] if self.result == K_NONE else [self.passed(self.result), T_I64]
        out = self.runtime(unit.name, args, [T_PTR, T_PTR] + [self.passed(t) for t in form], gives)
        status = out + len(gives) - 1
        left, on = m.branch(self.core("set", [status, m.number(T_I64, 0)]), -1, no, -1, no)
        m.enter([on], no, 0)
        if self.result == K_NONE:
            self.core("store word in vm", [m.number(T_I64, 0), self.file])
        elif self.result == K_FLOAT:
            self.core("store float in vm", [out, self.file])
        else:
            x = self.core("select", [out, m.number(T_I64, 2), m.number(T_I64, 0)]) if self.result == K_BOOL else out
            self.core("store word in vm", [x, self.file])
        m.give([m.number(T_I64, DONE)])
        m.enter([left], no, 0)
        m.give([self.core("and", [status, m.number(T_I64, GONE - 1)])])
        m.enter([full], no, 0)
        m.give([m.number(T_I64, 0)])
        self.b = unit
        tidy(m)
        return m

    def for_any(self) -> list[Flat]:
        """The unit as a call of dynamic code wants it: it takes Anys and gives one. None, where that needs more than a look at them."""
        unit = self.b
        form = self.form(self.f)
        types = self.image.types
        simple = [im.CLASS, im.STR]
        result = types[self.f.result] if 0 <= self.f.result < len(types) else [-1]
        if result[0] not in [im.NONE, im.INT, im.FLOAT, im.BOOL, *simple] and result[0] not in [13, 18, 21] and not (result[0] == im.OPT and types[result[1]][0] in simple):
            return []
        for i in range(len(form)):
            t = types[self.f.params[i]] if 0 <= self.f.params[i] < len(types) else [-1]
            if t[0] not in [im.INT, im.FLOAT, im.BOOL, *simple] and t[0] not in [13, 18, 21] and not (t[0] == im.OPT and types[t[1]][0] in simple) and not (i == 0 and t == [-1] and form[0] > K_CLASH):
                return []
        m = Flat(self.kit, unit.name + " for Anys")
        self.b = m
        m.start(m.block([]))
        file, frame = m.fresh(T_PTR), m.fresh(T_PTR)
        given = [m.fresh(T_I64) for _ in form]
        m.params = [file, frame] + given
        m.results = [T_I64, T_I64]
        no: list[int] = []
        other: list[int] = []
        args: list[int] = []
        for i in range(len(form)):
            args.append(self.any_argument(i, given[i], form[i], other))
        gives = [T_I64] if self.result == K_NONE else [self.passed(self.result), T_I64]
        out = self.runtime(unit.name, [file, frame] + args, [T_PTR, T_PTR] + [self.passed(t) for t in form], gives)
        status = out + len(gives) - 1
        left, on = m.branch(self.core("set", [status, m.number(T_I64, 0)]), -1, no, -1, no)
        m.enter([on], no, 0)
        zero = self.give_any(out)
        m.enter([left], no, 0)
        m.give([zero, status])
        if other:
            m.enter(other, no, 0)
            m.give([zero, m.number(T_I64, OTHER)])
        self.b = unit
        tidy(m)
        return [m]

    def any_argument(self, i: int, x: int, kind: int, other: list[int]) -> int:
        """Parameter i, of kind `kind`, out of the Any `x`: a way where it is of no such type goes to `other`."""
        m = self.b
        types = self.image.types
        no: list[int] = []
        of = types[self.f.params[i]] if 0 <= self.f.params[i] < len(types) else [-1]
        if kind == K_ANY and of[0] in [im.OPT, 18, 21]:  # (one of some types: None and an int by a look, an object by its type)
            members = [types[k] for k in of[1:]] if of[0] != im.OPT else [[im.NONE], types[of[1]]]
            cell = self.place(CELL + (1 << 30) + i)
            good: list[int] = []
            if [im.NONE] in members:
                left, on = m.branch(self.core("none of", [x, m.number(T_I64, 0)]), -1, no, -1, no)
                good.append(left)
                m.enter([on], no, 0)
            if [im.INT] in members:
                left, on = m.branch(self.core("none of", [self.core("lshr", [x, m.number(T_I64, 48)]), m.number(T_I64, 0xFFFF)]), -1, no, -1, no)
                good.append(left)
                m.enter([on], no, 0)
            slow, on = m.branch(self.no_object(x), -1, no, -1, no)
            m.enter([on], no, 0)
            far, on = m.branch(self.core("is set", [self.core("load word", [x]), self.core("load word", [cell])]), -1, no, -1, no)
            good.append(on)
            m.enter([slow, far], no, 0)
            said = self.runtime(f"vm {PARAM}", [self.place(FUNCTION + ITSELF), m.number(T_I64, i), x, cell], [T_PTR, T_I64, T_I64, T_PTR], [T_I64], ["writes(vm)"])
            left, on = m.branch(self.core("none of", [said, m.number(T_I64, 0)]), -1, no, -1, no)
            other.append(left)
            good.append(on)
            m.enter(good, no, 0)
            return x
        elif kind == K_ANY:
            return x
        elif kind <= K_FLOAT:
            y, far = self.op("py::any::try_float" if kind == K_FLOAT else "py::any::try_int", [x])
            left, on = m.branch(far, -1, no, -1, no)
            other.append(left)
            m.enter([on], no, 0)
            return y
        elif kind == K_BOOL:
            left, on = m.branch(self.core("is set", [self.core("and", [x, m.number(T_I64, -2)]), m.number(T_I64, 6)]), -1, no, -1, no)
            other.append(left)
            m.enter([on], no, 0)
            return self.core("none of", [x, m.number(T_I64, 7)])
        else:
            cell = self.place(CELL + (1 << 30) + i)
            slow, on = m.branch(self.no_object(x), -1, no, -1, no)
            m.enter([on], no, 0)
            far, on = m.branch(self.core("is set", [self.core("load word", [x]), self.core("load word", [cell])]), -1, no, -1, no)
            m.enter([on], no, 0)
            good = [m.go(-1, no)]  # (none yet)
            m.enter([slow, far], no, 0)
            said = self.runtime(f"vm {PARAM}", [self.place(FUNCTION + ITSELF), m.number(T_I64, i), x, cell], [T_PTR, T_I64, T_I64, T_PTR], [T_I64], ["writes(vm)"])
            left, on = m.branch(self.core("none of", [said, m.number(T_I64, 0)]), -1, no, -1, no)
            other.append(left)
            m.enter([on], no, 0)
            good.append(m.go(-1, no))
            m.enter(good, no, 0)
            return x

    def give_any(self, out: int) -> int:
        """Returns what the function gave, as an Any and no status; gives the constant 0."""
        m = self.b
        no: list[int] = []
        zero = m.number(T_I64, 0)
        if self.result == K_NONE:
            m.give([zero, zero])
        elif self.result == K_FLOAT:
            m.give([self.op("py::any::of_float", [out])[0], zero])
        elif self.result == K_BOOL:
            m.give([self.op("py::any::of_bool", [out])[0], zero])
        elif self.result <= K_INT:
            y, far = self.op("py::int::try_short", [out])
            large, on = m.branch(far, -1, no, -1, no)
            m.enter([on], no, 0)
            m.give([self.op("py::any::of_small", [y])[0], zero])
            m.enter([large], no, 0)
            m.give([self.runtime(f"vm {BOXES}", [out], [T_I64], [T_I64], ["writes(vm)"]), zero])
        else:
            m.give([out, zero])
        return zero

    def build(self) -> Flat:
        """Raises Refused where an instruction turns out not to be taken: `stop` says which, and it can be begun again."""
        self.decode()
        self.flow.at, self.flow.starts = self.at, self.starts
        self.liveness()
        self.loops = [False] * (len(self.f.code) + 1)
        for s in self.starts:
            last = self.block(s)[-1]
            to = self.jump(last)
            # (the end of a body that was put in leads back up to behind the call, and is no loop)
            if 0 <= to <= last and not (self.f.regions and self.f.region(last) != self.f.region(to)):
                self.loops[to] = True
        self.find_twins()
        self.find_loop()
        first = [UNSET if self.gen else self.kind_now(r) for r in range(self.f.nregs)]
        if self.whole and not self.gen:
            form = self.form(self.f)
            for r in range(self.f.nregs):
                if not self.live[0] >> r & 1:
                    first[r] = UNSET
                elif r >= len(form):  # (it is asked whether it was set: a frame's registers are 0 at first)
                    t = self.known[0][r]
                    first[r] = K_OBJECT if t == UNSET or t == K_CLASH or t == K_NONE or self.k.mir[t] < 0 else t
                elif form[r] > K_INT and form[r] != K_ANY:
                    t = self.known[0][r]  # (which may be a class below the one that it is declared for)
                    first[r] = t if t >= 0 and self.k.all[t][0] in [im.CLASS, im.OPT] and self.k.mir[t] == self.k.ref else form[r]
        self.regs = list(first)
        self.types()
        m = self.b
        m.start(m.block([]))
        self.file = m.fresh(T_PTR)
        self.frame = m.fresh(T_PTR)
        m.params = [self.file, self.frame]
        m.results = [T_I64]
        if self.gen:
            m.params.append(m.fresh(T_PTR))
            m.results = [T_I64, T_I64]
        elif self.whole:
            m.params += [m.fresh(self.passed(t)) for t in self.form(self.f)]
            if self.result != K_NONE:
                m.results = [self.passed(self.result), T_I64]
        for s in self.starts:
            self.made[s] = [-1] * len(self.before[s])
            some: list[list[int]] = []
            for _ in self.before[s]:
                none: list[int] = []
                some.append(none)
            self.ways[s] = some
        if self.gen:
            self.begin_gen()
        else:
            if self.whole:
                self.begin_whole(first)
            else:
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
            if w.gen >= 0:
                args.append(m.find(w.gen))
            if w.status >= 0 or w.absent >= 0:
                args.append(m.find(w.status if w.status >= 0 else w.absent))
            m.inst(self.kit.unreachable, args)
            m.here = -1
        reduce_params(m)
        return m

    def fill(self, s: int) -> None:
        pcs = self.block(s)
        self.redo_to = self.apart_to = -1
        if self.loops[s]:
            self.pc = s
            self.poll(s)
        for pc in pcs:
            self.pc = pc
            if pc > self.redo_to and (self.f.code[pc] & 255 == LSLICE or self.f.code[pc] & 255 == CALLN and self.image.natives[self.f.code[pc + 1]] == "slice3"):
                self.held_from(pc, pcs)
                if self.redo_to > pc:
                    self.redo = self.leaves(pc, self.regs, True)
            self.failed = self.redo if pc <= self.redo_to else self.apart_ways.get(pc) if pc <= self.apart_to else None
            if self.stops(pc):
                # (it counts as a guard does: code that is left all the time is slower than none)
                # (but for one that is about to raise: that is seldom, and slow anyway)
                raises = self.f.code[pcs[-1]] & 255 in [RAISE, RERAISE, HALT] or self.f.code[pc] & 255 == YIELD and not self.gen
                if self.f.code[pc] & 255 == CALLF and pc not in self.seen_words:
                    self.meets_value(pc)
                way = self.leaves(pc, self.regs, not raises)
                way.asks = not raises
                way.throws = self.f.code[pcs[-1]] & 255 in [RAISE, RERAISE, HALT]
                self.b.go(way.block, [])
                return
            was = list(self.regs)
            self.step(pc)
            self.regs_after, self.regs = self.regs, was
            try:
                self.one(pc)
            except Refused as e:
                self.stop[pc] = str(e)
                self.stopped[self.met(pc, was)] = True
                raise
            self.regs = self.regs_after
        if self.jump(pcs[-1]) < 0 and self.f.code[pcs[-1]] & 255 not in LEAVES and not self.suspends(pcs[-1]):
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
            m.exits[w.block] = True
            if w.counts:
                at = self.place(FAILS)
                left = self.core("add", [self.core("load word", [at]), m.number(T_I64, -64)])
                self.core("store word in vm", [m.number(T_I64, -1) if w.asks and self.recorded else left, at])
                # (the VM asks: another code for this loop is of no use where an instruction is not taken)
                self.core("store word in vm", [m.number(T_I64, -1 - w.last if w.asks else w.last), self.place(LAST)])
            elif w.throws:
                # (so many of them, and the VM looks whether they come too soon after each other for the code to be worth it: mir.inc, mir_pays)
                more = self.core("add", [self.core("load word", [self.place(THROWN)]), m.number(T_I64, -1)])
                self.core("store word in vm", [more, self.place(THROWN)])
                goes_on = self.core("not below", [more, m.number(T_I64, 0)])
                for at, x in [(FAILS, -1), (LAST, RAISING)]:
                    self.core("store word in vm", [self.core("select", [goes_on, self.core("load word", [self.place(at)]), m.number(T_I64, x)]), self.place(at)])
            k = 0
            lost = self.lose
            # (a call that was left: what is read behind it)
            at_pc = self.at[w.pc] if w.status >= 0 else w.pc
            live = self.live[at_pc]
            if w.mode == OPER:
                live |= self.masks[w.pc]
            if w.status >= 0:  # (and if it raised: what a handler reads)
                caught = 0
                for h in self.f.handlers:
                    if h.start <= w.pc < h.end:
                        caught |= self.wanted_by(h)
                if caught >> (self.f.code[w.pc] >> 8 & 255) & 1:
                    raise Refused("a call into a register that a handler reads")
                live |= caught
            plain = self.known[w.pc]
            written = 0
            for r in range(len(w.env)):
                if w.env[r] < 0:
                    if w.kinds[r] == K_CLASH and live >> r & 1:
                        raise Refused(f"a register whose value is not known where the unit is left: {r}, at {w.pc}")
                    if w.kinds[r] == K_NONE and live >> r & 1:
                        written |= 1 << r
                        at = self.core("ptradd", [self.file, m.number(T_I64, 8 * r)])
                        self.core("store word in vm", [m.number(T_I64, 0), at])
                    continue
                x = held[k]
                k += 1
                if not live >> r & 1 or m.find(w.env[r]) == m.find(self.loaded[r]) and self.loaded[r] >= 0 and not self.dirty >> r & 1:
                    continue
                written |= 1 << r
                if lost:
                    lost = False
                    continue
                at = self.core("ptradd", [self.file, m.number(T_I64, 8 * r)])
                self.write_for(w, r, x, w.kinds[r], plain[r], at)
            for r, q in self.twins.get(at_pc, []):
                if w.status >= 0 and (max(r, q) >= w.window or w.kinds[q] == UNSET):
                    continue  # (the other function's, or the result's)
                written |= 1 << r
                at = self.core("ptradd", [self.file, m.number(T_I64, 8 * r)])
                if w.env[q] >= 0:
                    self.write_for(w, q, held[sum([1 for x in w.env[:q] if x >= 0])], w.kinds[q], plain[q], at)
                elif w.kinds[q] == K_NONE:
                    self.core("store word in vm", [m.number(T_I64, 0), at])
            if self.whole or w.status >= 0 or w.absent >= 0:
                self.last_words(w, written, held[-1] if w.status >= 0 or w.absent >= 0 else -1, held[-2] if w.gen >= 0 else m.number(T_I64, 0))
                continue
            self.clear_window(w)
            m.give([m.number(T_I64, self.write_frames(w) | (1 << 32 if w.raises else 0))])

    def last_words(self, w: Way, written: int, more: int, gen: int) -> None:
        """The end of a way out of a function, or of a call: the frames, and a call that sees to the rest (mir.inc, mir_left)."""
        m = self.b
        status = more if w.status >= 0 else -1
        regions = self.open_at(w.pc)
        if self.whole:  # (whoever called it may not know which function it is)
            self.core("store word in vm", [self.core("word of", [self.place(FUNCTION + ITSELF)]), self.frame])
        pc = self.write_frames(w)
        inner = self.f.regions[regions[-1]] if regions else None
        frames = len(regions)
        first = 0 if self.whole else self.f.regions[regions[0]].shift if regions else self.f.nregs
        end = inner.shift + inner.nregs if inner is not None else self.f.nregs
        if status >= 0:
            # the frame of the function that was called, and where this one goes on
            a = self.f.code[w.pc] >> 8 & 255
            fp = self.offset(self.frame, FRAME * frames)
            here, base = (inner.function, inner.start) if inner is not None else (ITSELF, 0)
            self.core("store word in vm", [self.core("word of", [self.place(WORD + (here << 20) + self.at[w.pc] - base)]), self.offset(fp, 8)])
            fp = self.offset(fp, FRAME)
            words = [(16, self.core("word of", [self.offset(self.file, 8 * w.window)]))]
            words += [(24, m.number(T_I64, a - (inner.shift if inner is not None else 0) | w.mode)), (32, gen), (40, m.number(T_I64, 0))]
            for at, value in words:
                self.core("store word in vm", [value, self.offset(fp, at)])
            end = w.window
            written |= 1 << a  # (it is the result's)
            frames += 1
        else:
            status = m.number(T_I64, pc | GONE | (1 << 32 if w.raises else 0))
        zero = 0
        for r in range(first, end):
            if not written >> r & 1:
                zero |= 1 << r
        absent = more if w.absent >= 0 else m.number(T_PTR, 0)
        args = [self.file, m.number(T_I64, zero), m.number(T_I64, end | frames << 32), status, self.place(THIS), absent]
        said = self.runtime(f"vm {LEFT}", args, [T_PTR, T_I64, T_I64, T_I64, T_PTR, T_PTR], [T_I64])
        if not self.whole:
            m.give([self.core("and", [said, m.number(T_I64, GONE - 1)])])
        elif self.gen:
            m.give([m.number(T_I64, 0), said])
        elif self.result == K_NONE:
            m.give([said])
        else:
            m.give([self.nothing_of(self.passed(self.result)), said])

    def write_for(self, w: Way, r: int, x: int, t: int, to: int, at: int) -> None:
        try:
            self.write(x, t, to, at)
        except Refused as e:
            raise Refused(f"{e}: register {r}, {t} for {to}, at {w.pc}") from e

    def write(self, x: int, t: int, to: int, at: int) -> None:
        """A value into a VM register whose type is `to`."""
        if t == UNSET:
            raise Refused("a register that holds nothing")
        if to == K_ANY and self.is_tuple(t):
            self.core("store word in vm", [self.boxed_tuple(x, t), at])
        elif t == K_OBJECT or self.k.mir[t] == self.k.ref or t == K_ANY:
            self.core("store word in vm", [x, at])
        elif to == K_CLASH:
            raise Refused("a number in a register that may hold an Any there")
        elif to == K_ANY:
            self.core("store word in vm", [self.convert(x, t, to), at])
        elif to != UNSET and to != K_CLASH and self.k.all[to] != UNKNOWN and self.k.mir[to] != self.k.mir[t]:
            # (where the image does not say the type, as of what a function value gives, it is the value's own: no Any is made of one)
            raise Refused("a register whose type is not known where the loop is left")
        elif t == K_FLOAT:
            self.core("store float in vm", [x, at])
        elif t == K_BOOL:
            self.core("store word in vm", [self.core("select", [x, self.b.number(T_I64, 2), self.b.number(T_I64, 0)]), at])
        else:
            self.core("store word in vm", [x, at])

    def finished(self) -> Flat:
        f = self.build()
        fewer_branches(f, ["field", "size", "fixed"])
        forward_loads(f, ["field", "size", "fixed"])
        r = find_ranges(f)
        self.write_ways()
        assert r.now >= -1
        tidy(f)
        while go_past(f):
            tidy(f)
        if words_for_truths(f):
            drop_unused(f)
        g = f.graph()
        if self.whole:
            if not self.recorded and not self.returns:
                raise Refused("; ".join(["never at its end"] + [f"{pc}: {self.stop[pc]}" for pc in range(len(self.stop)) if self.stop[pc]]))
        elif not self.recorded and not any([g.back_edge(p, b) for b in g.order for p in g.preds[b]]):
            raise Refused("; ".join(["always left"] + [f"{pc}: {self.stop[pc]}" for pc in range(len(self.stop)) if self.stop[pc]]))
        return f


def method_of(image: im.Image, t: list[int], slot: int) -> str:
    """The function that an object's class, by its type, has in a slot; "" if that is not known."""
    if t[0] == im.OPT:
        t = image.types[t[1]]
    if t[0] != im.CLASS or t[1] >= len(image.classrefs) or image.classrefs[t[1]] not in image.classes:
        return ""
    table = image.classes[image.classrefs[t[1]]].vtable
    return table[slot] if slot < len(table) else ""


def no_code(name: str) -> bool:
    """A native of which natives.sig says no effects, but which runs no code of the program and wants no frame."""
    first = name.partition(".")[0] if "." in name else ""
    if first == "struct":
        return name != "struct.number"
    return first in ["b", "binascii", "bytearray", "fixed", "int", "random", "str", "arr", "flag"] or first == "re" and name != "re.poll" or name in ["len_result", "hash_result", "id", "bit_count", "range_count", "range_last", "list.as_floats", "list.boxed_t", "list.erase_slice", "list.set_slice", "slice3", "object.field_set"]


def may_call(name: str) -> bool:
    """... or one that may: a key's or an item's method, a function it is given."""
    first = name.partition(".")[0] if "." in name else ""
    if first == "":
        return name in ["hash", "divmod_f"] or name.partition("_")[0] in ["max", "min", "max2", "min2"]
    if name == "dict.walk":  # (it writes registers beside its result)
        return False
    return first in ["dict", "set", "tuple", "tupleof", "math"] or name.startswith("list.sort_")


def never_held() -> list[int]:
    return []


class Session:
    """The compiler as the VM holds it: the images it was shown, by number."""

    def __init__(self) -> None:
        self.table = core_table()
        extend(self.table)
        self.images: list[Kinds] = []
        self.inliners: list[Inliner] = []
        self.known: list[dict[str, list[list[int]]]] = []  # by image and function: the registers' types before each instruction
        self.catching: list[dict[str, int]] = []  # by image: the functions whose values hold others' variables, and how many
        self.sites: list[dict[str, tuple[str, int, int]]] = []  # ... and where a value is made of each: the function, the pc and the first register
        self.serves: list[bool] = []  # ... and whether dynamic code calls functions
        self.said = ""  # why the last loop was refused
        self.guards = 0
        self.form_ = 0
        self.small = False  # neither a loop nor a call in it: the VM's own code does as well
        self.recorded: list[int] = []
        self.laid: dict[tuple[int, str, int], Func] = {}  # what a unit was made of last: with the bodies in it
        self.avoided: dict[tuple[int, str, int], list[str]] = {}  # ... the functions that do not go in there: the unit was always left in them
        self.laid_types: dict[tuple[int, str, int], list[list[int]]] = {}  # ... and the types there
        self.learnt: dict[tuple[int, str], dict[int, int]] = {}  # by function: by its own pc, what was met there, in whichever unit
        self.noted: dict[tuple[int, str], dict[int, int]] = {}  # ... and what the VM's own code met there: taken where no unit knows better
        self.learnt_some = False  # a unit met something that this one is made with

    def note(self, number: int, notes: list[int]) -> None:
        """What the VM's own code met before there was a unit: a function's place in the image, a pc (and MET), and a word or a type."""
        names = {at: name for name, at in self.images[number].image.places.items()}
        for i in range(0, len(notes), 3):
            if notes[i] in names:
                of = (number, names[notes[i]])
                if of not in self.noted:
                    self.noted[of] = {}
                self.noted[of][notes[i + 1]] = notes[i + 2]

    def open(self, data: bytes, signatures: str) -> int:
        image = read_image(data)
        image.signatures = read_signatures(signatures)
        self.images.append(Kinds(image, self.table))
        self.inliners.append(Inliner(self.images[-1], ALLOWED, MOST))
        self.known.append({})
        catching: dict[str, int] = {}
        sites: dict[str, tuple[str, int, int]] = {}
        serves = False
        for name in image.functions:
            func = image.functions[name]
            code = Code(func)
            code.decode()
            for pc in range(len(func.code)):
                if code.at[pc] >= 0:
                    op, _, b, c = code.parts(pc)
                    if op == FUNC and c:
                        sites[image.funcrefs[func.code[pc + 1]]] = (name, pc, b)
                        catching[image.funcrefs[func.code[pc + 1]]] = c
                    elif op == DYN and func.code[pc + 1] & 255 in [D_METHOD, D_CALL] or op == DYN2 and len(self.inliners[-1].having(operator(func.code[pc + 1]))) > 0:
                        serves = True
        self.catching.append(catching)
        self.sites.append(sites)
        self.serves.append(serves)
        return len(self.images) - 1

    def closed(self, number: int, func: Func) -> None:
        """The types of the values of the function around it, where the image does not say them: as they are where the function value is made."""
        outer, pc, first = self.sites[number].pop(func.name)
        kinds = self.images[number]
        around = self.types(number, kinds.image.functions[outer])[pc]
        for i in range(self.catching[number][func.name]):
            r = len(func.params) + i
            if r not in func.declared and around and around[first + i] >= 0:
                t = kinds.all[around[first + i]]
                if t in kinds.image.types:
                    func.declared[r] = kinds.image.types.index(t)

    def types(self, number: int, func: Func) -> list[list[int]]:
        """The types of the general form, which are what the VM's registers hold."""
        have = self.known[number]
        if func.name in have and not func.regions:
            return have[func.name]
        kinds = self.images[number]
        if func.name in self.sites[number]:
            self.closed(number, func)
        flow = Flow(kinds.image, func, kinds.image.signatures)
        flow.run()
        none: list[int] = []
        out = [none] * len(func.code)
        never: dict[int, int] = {}
        forms: dict[str, list[int]] = {}
        ask = Unit(kinds, func, -1, out, never_held(), -1, 1, 0, never, forms, self.inliners[number])
        ask.decode()
        for pc in range(len(func.code)):
            if ask.at[pc] >= 0:
                ask.masks[pc] = ask.read_mask(pc)
        # (what reads a constant may ask for the types there: a second time with what the constants are)
        for again in [False, True]:
            if again:
                # (one that is read behind a branch is an Any there too: once more from the start)
                for s in flow.starts:
                    pcs = flow.block(s)
                    for pc in pcs:
                        w = func.code[pc]
                        if w & 255 == LOADK and w >> 16 in kinds.image.raw and out[pc] and all([not ask.masks[p] >> (w >> 8 & 255) & 1 and (p <= pc or ask.writes(p) != w >> 8 & 255) for p in pcs if p > pc]) and ask.reads_any(pc):
                            flow.anys.append(pc)
                if flow.anys:
                    flow.run()
            for s in flow.before:
                flow.enter(s)
                for pc in flow.block(s):
                    regs = [UNSET] * func.nregs
                    for r in flow.regs:
                        t = flow.regs[r]
                        regs[r] = kinds.of(t)
                    out[pc] = regs
                    flow.step(pc)
                    w = func.code[pc]
                    if again and w & 255 == LOADK and w >> 16 in kinds.image.raw and ask.reads_any(pc):
                        flow.regs[w >> 8 & 255] = T_ANY
        if not func.regions:
            have[func.name] = out
        return out

    def form(self, number: int, f: Func) -> list[int]:
        """What the parameters of a function are."""
        known = self.types(number, f)[0]
        return known[: len(f.params)] if known else [UNSET] * len(f.params)

    def with_bodies(self, number: int, func: Func, head: int, avoided: list[str] | None = None) -> Func:
        """With the bodies of short functions in place of the loop's calls."""
        whole = head < 0
        inliner = self.inliners[number]
        code = Code(func)
        code.decode()
        if head < 0:
            head = 0
        last = len(func.code) if whole else head
        for pc in range(head, len(func.code)):
            if code.at[pc] >= 0 and code.jump(pc) == head:
                last = pc
        sites = [pc for pc in range(head, last) if code.at[pc] >= 0 and inliner.calls(func, pc)]
        if not sites:
            return func
        # (the types of what may go in, for its methods' calls)
        types = self.known[number]
        self.types(number, func)
        kinds = self.images[number]
        todo = [func.name]
        seen: list[str] = []
        while todo:
            name = todo.pop()
            if name in seen or name not in inliner.image.functions or len(seen) > 100:
                continue
            seen.append(name)
            f = inliner.image.functions[name]
            if name != func.name and len(f.code) > 4 * LONGEST:
                continue
            known = self.types(number, f)
            c = Code(f)
            c.decode()
            places = sites if name == func.name else list(range(len(f.code)))
            for pc in places:
                if c.at[pc] >= 0 and f.code[pc] & 255 in [DYN, DYN2] and inliner.calls(f, pc) and known:
                    todo += [x for _, x in inliner.by_name(f, pc, known[pc])]
                elif c.at[pc] >= 0 and f.code[pc] & 255 in [CALL, CALLV]:
                    to = inliner.callee(f, pc, known)
                    todo.append(to)
                    if not to and known and known[pc] and known[pc][f.code[pc] >> 8 & 255] >= 0:
                        todo += [x for _, x in inliner.told_apart(kinds.all[known[pc][f.code[pc] >> 8 & 255]], f.code[pc + 1])]
        out = inliner.put(func, sites, types, [] if avoided is None else avoided)
        return out if out.regions else func

    def layout(self, number: int, name: str, head: int) -> Func:
        """A function with the bodies that go in: the same each time, as pcs in it are given back."""
        key = (number, name, head)
        if key not in self.laid:
            self.laid[key] = self.with_bodies(number, self.images[number].image.functions[name], head, self.avoided.get(key, []))
        return self.laid[key]

    def avoids(self, number: int, name: str, head: int, words: dict[int, int]) -> dict[int, int]:
        """The unit was left for good at an instruction of a body that went in: that function stays a call from now on. What was met in the bodies is
        kept by their functions; here only what is the unit's own stays, as the others have new places."""
        func = self.layout(number, name, head)
        at = [w & (1 << 40) - 1 for w in words if w >= 0 and w >> 40 == AVOID >> 40]
        self.shared(number, name, head, {w: words[w] for w in words if w >> 40 != AVOID >> 40})
        key = (number, name, head)
        for pc in at:
            i = func.region(pc) if func.regions else -1
            if i >= 0:
                self.avoided[key] = self.avoided.get(key, []) + [func.regions[i].name]
        self.laid.pop(key)
        self.laid_types.pop(key, None)
        length = len(self.images[number].image.functions[name].code)
        return {w: words[w] for w in words if w < 0 or w >> 40 != AVOID >> 40 and w & (1 << 40) - 1 < length}

    def shared(self, number: int, name: str, head: int, words: dict[int, int]) -> dict[int, int]:
        """What was met at the places of this unit (`words`, by its pcs) is kept by the function that each is in; and what is known of these
        functions from other units is given with it."""
        func = self.layout(number, name, head)
        for at in words:
            pc, how = at & (1 << 40) - 1, at >> 40
            if at < 0 or how & 32:  # (NO_MORE; an index that was negative is this unit's matter)
                continue
            i = func.region(pc) if func.regions else -1
            if i >= 0 and pc >= func.regions[i].end:
                continue
            of = (number, func.regions[i].name if i >= 0 else name)
            own = at - (func.regions[i].start if i >= 0 else 0)
            if of not in self.learnt:
                self.learnt[of] = {}
            have = self.learnt[of]
            none = 0 if how & 16 else 4096
            # (a place that met something else once stays one of which nothing is known)
            have[own] = none if own in have and (have[own] == none or how & 16 and have[own] != words[at]) else words[at]
        out = dict(words)
        places = [(name, 0)] + [(x.name, x.start) for x in func.regions]
        for of_name, start in places:
            some = self.learnt.get((number, of_name))
            if some is not None:
                for own in some:
                    if own + start not in out:
                        out[own + start] = some[own]
        self.learnt_some = len(out) > 0
        for of_name, start in places:
            some = self.noted.get((number, of_name))
            if some is not None:
                for own in some:
                    if own + start not in out:
                        out[own + start] = some[own]
        return out

    def unit(self, number: int, name: str, head: int, held: list[int], fail: int, every: int, versions: int, lose: bool, layout: int, seen: dict[int, int], bodies: bool) -> list[Flat]:
        kinds = self.images[number]
        func = kinds.image.functions[name]
        if func.nregs > MOST:
            self.said = "many registers"
            return []
        if bodies:
            func = self.layout(number, name, head)
            if not func.regions:
                return []
        key = (number, name, head)
        if func.regions and key not in self.laid_types:
            self.laid_types[key] = self.types(number, func)
        known = self.laid_types[key] if func.regions else self.types(number, func)
        self.said = ""
        if not known[max(head, 0)]:
            self.said = "nothing leads there"
            return []
        stop = [""] * len(func.code)
        forms: dict[str, list[int]] = {}
        code = Code(func)
        code.decode()
        gen = head < 0 and func.code[0] & 255 == GEN
        if head < 0 and not gen:
            forms[func.name] = self.form(number, func)
        for pc in range(len(func.code)):
            if code.at[pc] >= 0 and func.code[pc] & 255 in [CALL, CALLV] and known[pc]:
                a = func.code[pc] >> 8 & 255
                if func.code[pc] & 255 == CALL:
                    to = kinds.image.funcrefs[func.code[pc + 1]]
                else:
                    to = method_of(kinds.image, kinds.all[known[pc][a]], func.code[pc + 1]) if known[pc][a] >= 0 else ""
                some = [to]
                if func.code[pc] & 255 == CALLV and known[pc][a] >= 0:
                    some += [f for _, f in self.inliners[number].told_apart(kinds.all[known[pc][a]], func.code[pc + 1])]
                for to in some:
                    if to in kinds.image.functions and to not in forms:
                        forms[to] = self.form(number, kinds.image.functions[to])
        general = self.learnt_some
        stopped: dict[str, bool] = {}
        wants = False
        for _ in range(4 * FEW):
            u = Unit(kinds, func, head, known, held, fail, every, layout, seen, forms, self.inliners[number])
            u.stop, u.stopped = stop, stopped
            u.general = general
            u.catches = self.catching[number].get(name, 0)
            u.versions = versions
            u.lose = lose
            before = len(stopped)
            try:
                f = u.finished()
                self.guards = u.guards
                if u.wants_general and not u.recorded and not general:
                    # (nothing that a run could tell: once more, with the VM for what is not known)
                    general = True
                    stop = [""] * len(func.code)
                    stopped.clear()
                    continue
                self.recorded = u.recorded
                self.form_ = u.form_number(func) if head < 0 and not gen else 0
                self.small = not gen and not u.calls and not any(u.loops)
                if gen:
                    return [f]
                return [u.way_in(), f] + (u.for_any() if self.serves[number] else []) if head < 0 else [f]
            except Refused as e:
                self.said = str(e)
            except MirError as e:
                self.said = str(e)
                return []
            wants = wants or u.wants_general
            if len(stopped) == before or stop[max(head, 0)]:
                if not wants or general:
                    return []
                general = True
                stop = [""] * len(func.code)
                stopped.clear()
        return []

    def compile(self, number: int, name: str, head: int, held: list[int], fail: int, every: int, registers: int, lose: bool, layout: int, seen: list[int]) -> list[int]:
        """`head`: -1: the whole function. The guards, where the unit begins (behind the way in from the VM; and 1 << 32: it is small), the unit's form, how many places want an address, each of these and which one (PLACES); then the bytes; then the pcs whose Anys it
        records, and how many. []: the loop is not taken. `lose`: a test, in which each way out forgets a register. `layout`: see Unit. `seen`:
        pcs, each with the word that was recorded there."""
        code = b""
        symbols: list[tuple[int, str]] = []
        refused_by_code = False
        unit = anys = 0
        words = {seen[i]: seen[i + 1] for i in range(0, len(seen), 2)}
        if self.images[number].image.functions[name].nregs <= MOST:
            if any([w >= 0 and w >> 40 == AVOID >> 40 for w in words]):
                words = self.avoids(number, name, head, words)
            words = self.shared(number, name, head, words)
        # (first with the bodies of what is called; blocks of several versions may make a loop with two ways in)
        for bodies, versions in [(True, VERSIONS), (True, 1), (False, VERSIONS), (False, 1)]:
            if versions == 1 and not refused_by_code:
                continue
            refused_by_code = False
            f = self.unit(number, name, head, held, fail, every, versions, lose, layout, words, bodies)
            if not f:
                continue
            try:
                near = NEAR_QUICK + [x for g in f for x in g.symbols if x in NEAR_PLACES or x.startswith("vm ") and int(x[3:]) >= MADE and int(x[3:]) - MADE >> 40 in [MADE_ROOM, MADE_CLASS, MADE_BLOCK, ITERATOR_ROOM]]
                code, starts, symbols = compile_flat(f, registers, near + [f"vm {k}" for k in range(len(PLACES)) if PLACES[k] in NEAR_PLACES])
                unit = starts[f[1].name] if len(f) > 1 else 0
                anys = starts[f[2].name] if len(f) > 2 else 0
                break
            except NoCode as e:
                self.said = str(e)
                refused_by_code = True
        if not code:
            return []
        out = [self.guards, unit | (1 << 32 if head < 0 and self.small else 0), self.form_, anys, len(symbols)]
        for at, symbol in symbols:
            out += [at, int(symbol[3:]) if symbol.startswith("vm ") else PLACES.index(symbol)]
        for b in code:
            out.append(b)
        return out + self.recorded + [len(self.recorded)]
