# SPDX-License-Identifier: MIT
"""What the checker of bodies knows (docs/design/self-hosting-checker.md, "The contract"): the program's state, a module's,
a body's, and what it reports. Each is an object given to who needs it: no state is a module's variable, so two bodies
can be checked beside each other.

The compiler's are tables and references at the top of modules (Context, Narrow, the scope `fs`); each field here names
the ones it is."""

from __future__ import annotations

from dataclasses import dataclass, field

from hir import hir
from hir.hir import Cls, Const, Enum, Func, Program, TNone, Ty, Var
from hir.type_ops import Types
from semantic.unset import Unset
from syntax.pyast import Expr


@dataclass(eq=False)
class Options:
    """What the program is built with; it does not change."""

    big_ints: bool = True
    threads: bool = False


# -- what a module's name stands for (Context.global) -----------------------------------------


@dataclass(eq=False)
class BClass:
    cls: Cls


@dataclass(eq=False)
class BFunc:
    func: Func


@dataclass(eq=False)
class BConst:
    const: Const


@dataclass(eq=False)
class BModule:
    """random, sys, array; or what cffi generates of the module `name`: its lib, or its ffi."""

    name: str
    cffi: bool = False
    lib: bool = False


@dataclass(eq=False)
class BTyping:
    """A name of typing's and the like the checker itself knows: dataclass, Final, Iterator."""

    name: str


@dataclass(eq=False)
class BEnum:
    enum: Enum


@dataclass(eq=False)
class BAlias:
    ty: Ty


@dataclass(eq=False)
class BVar:
    var: Var


Binding = BClass | BFunc | BConst | BModule | BTyping | BEnum | BAlias | BVar


@dataclass(eq=False)
class ModuleState:
    name: str
    dynamic: bool
    names: dict[str, Binding]
    tree: str = ""  # its syntax tree after the passes over it, as ast_text.py writes one
    # the members of its Enums of dynamic code, by the class: each with the one it is another name of (Dynamic.own_enums)
    enums: dict[str, dict[str, str]] = field(default_factory=dict)
    no_match_args: list[str] = field(default_factory=list)  # its dataclasses declared with match_args=False


class ProgramState:
    def __init__(self, program: Program, options: Options) -> None:
        self.program = program
        self.options = options
        self.types = Types(program)
        self.unset = Unset(program)
        self.modules: dict[str, ModuleState] = {}


@dataclass(frozen=True)
class Warning:
    file: str
    line: int
    col: int
    text: str


class Report:
    """What is told of the program. A run that is thrown away gives back what it was before (mark, back_to). An error is
    raised (pyast.SourceError), its text written once, where the rule is."""

    def __init__(self) -> None:
        self.warnings: list[Warning] = []

    def mark(self) -> int:
        return len(self.warnings)

    def back_to(self, mark: int) -> None:
        del self.warnings[mark:]


# -- narrowing (Narrow) -----------------------------------------------------------------------


@dataclass(frozen=True)
class Place:
    """What a test may narrow: a local (its id; 0: self) or a field path from one, x.a.b."""

    var: int
    fields: tuple[str, ...] = ()


@dataclass(frozen=True)
class Narrowing:
    """What is known of a place, the latest first in a list of them. `kind`:

    test        what a test told, or an assignment (`assigned`)
    value       a value of a Literal or an Enum in a field, which holds while no code that may change it has run: while
                BodyState.code_ran is `count`
    unchecked   of a variable a call may change, read without a check while BodyState.loud is `count`
    assigned    the last assignment of a variable functions share: for where paths meet, no read is narrowed by it
    subject     the local `count` holds a match statement's subject, which is this place"""

    place: Place
    ty: Ty
    kind: str = "test"
    count: int = 0
    assigned: bool = False


class TestNarrowing:
    """What a test the checker wrote itself tells where it holds (Context.match_narrowing), by the test."""

    def __init__(self, test: Expr, narrows: list[tuple[Place, Ty]]) -> None:
        self.test = test
        self.narrows = narrows


# -- a body -----------------------------------------------------------------------------------


@dataclass(eq=False)
class BodyState:
    """A function's, a method's or a module's body while it is checked (Context.fscope and fctx, and Narrow's tables)."""

    program: ProgramState
    module: ModuleState
    report: Report
    self_cls: Cls | None = None
    in_init: bool = False
    returns: Ty = field(default_factory=TNone)
    yields: Ty | None = None
    # the scope
    vars: dict[str, Var] = field(default_factory=dict)  # the locals typed so far
    scoped: list[tuple[str, Var]] = field(default_factory=list)  # a handler's, a comprehension's own, the innermost first
    local_names: dict[str, bool] = field(default_factory=dict)  # every name the body assigns
    cells: dict[str, bool] = field(default_factory=dict)  # the locals a nested function writes
    unbound: list[str] = field(default_factory=list)  # the names an except clause bound and unbound
    params: list[str] = field(default_factory=list)
    nonlocals: list[str] = field(default_factory=list)
    captures: list[Var] = field(default_factory=list)  # a closure's outer locals it reads
    uses_self: bool = False
    outer: "BodyState | None" = None  # a closure's enclosing function
    binding: str = "instance"  # what self and cls name: "instance", "static" or "class"
    binding_parameter: str | None = None  # of a class method's generator: the parameter that is the class
    type_vars: list[str] = field(default_factory=list)
    # where it is
    loops: int = 0
    in_finally: int | None = None  # inside a finally clause: the loops around it
    handlers: list[Var | None] = field(default_factory=list)
    in_comprehension: bool = False
    dynamic: bool = False  # dynamic code's rules hold
    in_progress: list[str] = field(default_factory=list)  # the classes whose __init__ is being checked for their fields
    # what tests and assignments tell
    narrowed: list[Narrowing] = field(default_factory=list)
    subjects: dict[int, Place] = field(default_factory=dict)  # the locals that hold a match statement's subject
    held: dict[int, Var] = field(default_factory=dict)  # by the statement that takes a read early: the variable read
    walrus: dict[int, Var] = field(default_factory=dict)  # by the last statement of a := : its variable
    code_ran: int = 0
    loud: int = 0
    tests: dict[int, TestNarrowing] = field(default_factory=dict)  # by the test's id()

    # -- names --

    def local(self, name: str) -> Var | None:
        """A local, or in a closure an outer local, which the closure then captures."""
        for n, v in self.scoped:
            if n == name:
                return v
        if name in self.vars:
            return self.vars[name]
        if name in self.local_names or self.outer is None:
            return None
        found = self.outer.local(name)
        if found is not None and not found.is_global and not any(found is c for c in self.captures):
            self.captures.append(found)
        return found

    def bound(self, name: str) -> Binding | None:
        """What a name stands for in the module, where no local hides it."""
        if self.local(name) is not None or name in self.local_names:
            return None
        names = self.module.names
        return names[name] if name in names else None

    def is_builtin(self, name: str) -> bool:
        """Neither a local nor the module's: a built-in's name, or an unknown one."""
        return self.local(name) is None and name not in self.local_names and name not in self.module.names

    # -- narrowing --

    def note_subject(self, v: Var, place: Place) -> None:
        """What is told of v, which holds a match statement's subject, is told of that place too."""
        self.subjects[v.id] = place
        self.narrowed = [Narrowing(place, TNone(), "subject", v.id)] + self.narrowed

    def forget_assigned(self, v: Var) -> None:
        """v as it is declared, where only its last assignment narrows it."""
        place = Place(v.id)
        for n in self.narrowed:
            if n.place == place and n.kind == "test":
                if n.assigned:
                    self.narrowed = [m for m in self.narrowed if m.place != place or m.kind != "test"]
                return

    def place_of(self, x: hir.Expr) -> Place | None:
        """The place an expression reads, if a test of it narrows one (Narrow.narrow_key)."""
        match x.e:
            case hir.Local(v):
                return Place(v.id)
            case hir.Comp(body):
                w = self.statement_variable(body)
                if w is not None:
                    return Place(w.id)
                y = attribute_read(body)
                return None if y is None else self.place_of(y)
            case hir.Field(o, f):
                return Place(0, (f.name,)) if is_self(o) else self.field_of(o, f.name)
            case hir.NarrowedAs(y, _, None) | hir.NotNone(y):
                return self.place_of(y)
            case hir.Call(hir.CBuiltin(hir.Builtin(cpp="snakehead::free_var")), [y, *_]):
                return self.place_of(y)
            case hir.Call(hir.CBuiltin(hir.Builtin(cpp="snakehead::exception_cause")), [y]):
                return self.field_of(y, "__cause__")
            case hir.Call(hir.CBuiltin(hir.Builtin(cpp="snakehead::exception_context")), [y]):
                return self.field_of(y, "__context__")
            case _:
                return None

    def field_of(self, o: hir.Expr, name: str) -> Place | None:
        """The place of a field of the object o reads: also of a union's local narrowed to the member."""
        base: Place | None = None
        match o.e:
            case hir.UnionGet(hir.Expr(e=hir.Local() | hir.Field()) as y):
                base = self.place_of(y)
            case _:
                base = self.place_of(o)
        return None if base is None else Place(base.var, base.fields + (name,))

    def statement_variable(self, body: list[hir.Stmt]) -> Var | None:
        """Of a read taken early, or of a := : the variable."""
        if len(body) == 1 and body[0].id in self.held:
            return self.held[body[0].id]
        if len(body) > 0 and body[-1].id in self.walrus:
            return self.walrus[body[-1].id]
        return None


def is_self(x: hir.Expr) -> bool:
    match x.e:
        case hir.Leaf("self"):
            return True
        case _:
            return False


def attribute_read(body: list[hir.Stmt]) -> hir.Expr | None:
    """The read of an attribute both a class and its objects have (Hir.own_attribute_read)."""
    if len(body) == 0:
        return None
    match body[-1].s:
        case hir.If(hir.Expr(e=hir.Test("has_field")), [hir.Stmt(s=hir.Assign(_, hir.Expr(e=hir.Field()) as y))], _):
            return y
        case _:
            return None
