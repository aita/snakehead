# SPDX-License-Identifier: MIT
"""The C++ of an import cycle (compiler/ocaml/src/cpp/cycle_unit.ml): the modules of a strongly connected
component of the imports share one unit, since C++ modules (and headers) cannot import each other in
a cycle.

- One interface unit (`export module <first>.cycle_;`), or in the header form one header, holds
  every member's declarations, each in its own namespace. A module's declarations keep their order;
  those of the members are interleaved where one needs another's: a base class, a value field, a
  constant, an Enum (what C++ needs complete, or defined, before its use). Every class of the cycle
  is declared first, so a pointer to another member's class needs nothing more in a declaration. A
  body needs the class itself, so the bodies come after every class (body_last).
- Each member keeps its implementation unit, or its source in the header form.
- Each member keeps its module name through a forwarding module, or a forwarding header."""

from __future__ import annotations

from dataclasses import dataclass

from base.chars import APOSTROPHE, BACKSLASH, CLOSE_BRACE, OPEN_BRACE, QUOTE, SLASH, SPACE, is_ident
from cpp.cpp import DBlank, DComment, Decl, DFunc, DNamespace, DStruct, DText, File, Func
from cpp.emit import decl_text, signature
from cpp.split import is_member_definition, strip_default, words


def unit_name(first: str) -> str:
    """The C++ name of a cycle's unit: its first member's, and a part no Python module's C++ name
    ends with."""
    return first + ".cycle_"


@dataclass
class Atom:
    """A piece of a member's declarations, in its namespace: what is moved as one."""

    ns: str
    exported: bool
    decls: list[Decl]
    text: bytes  # the C++ it prints, read for the names of other members it uses
    defines: str | None  # the name it defines, for the other members' uses
    cls: str | None  # the forward declaration of the class it defines


class OrderError(Exception):
    """The C++ of an import cycle that no order of its definitions compiles."""


def braces(text: str) -> int:
    """The braces a line of C++ opens, less those it closes (not in literals or a comment)."""
    t = text.encode("utf-8")
    depth = 0
    quote = 0
    i = 0
    while i < len(t):
        c = t[i]
        if quote != 0:
            if c == BACKSLASH:
                i += 1
            elif c == quote:
                quote = 0
        elif c == QUOTE or c == APOSTROPHE:
            quote = c
        elif c == SLASH and t.startswith(b"//", i):
            return depth
        elif c == OPEN_BRACE:
            depth += 1
        elif c == CLOSE_BRACE:
            depth -= 1
        i += 1
    return depth


def ident_before(t: str, k: int) -> str | None:
    """The identifier ending just before k in t (spaces skipped)."""
    head = t[:k].rstrip(" ")
    b = len(head)
    while b > 0 and is_ident(ord(head[b - 1])):
        b -= 1
    return head[b:] if b < len(head) else None


def first_word(s: str) -> str:
    return s.strip().split(" ")[0]


def class_parts(name: str) -> tuple[str, str]:
    """A class's template head and its name ("template <class T> Box final")."""
    if name.startswith("template <"):
        k = name.index(">")
        return (name[: k + 1] + " ", first_word(name[k + 1 :]))
    return ("", first_word(name))


def text_defines(text: str) -> str | None:
    """What a line of text defines at namespace scope: an Enum, a type alias, a function (declared or
    defined), a variable or a constant; none for a forward declaration or a comment."""
    t = text.strip()
    if t == "" or t.startswith("//") or t.startswith("#"):
        return None
    eq = t.find("=")
    if t.startswith("using "):
        return ident_before(t, eq if eq >= 0 else len(t))
    if t.startswith("enum "):
        rest = t[5:].removeprefix("class ")
        if rest == t[5:]:
            rest = rest.removeprefix("struct ")
        b = 0
        while b < len(rest) and is_ident(ord(rest[b])):
            b += 1
        return rest[:b] if b > 0 else None
    paren = t.find("(")
    brace = t.find("{")
    if (t.startswith("struct ") or t.startswith("template")) and t.endswith(";") and brace < 0 and paren < 0:
        return None
    if eq < 0 or 0 <= brace < eq:
        eq = brace
    if paren >= 0 and (eq < 0 or paren < eq):
        return ident_before(t, paren)
    if eq >= 0:
        return ident_before(t, eq)
    semi = t.find(";")
    return ident_before(t, semi) if semi >= 0 else None


def make_atom(ns: str, exported: bool, decls: list[Decl]) -> Atom:
    atom = Atom(ns, exported, decls, "".join([decl_text(d) for d in decls]).encode("utf-8"), None, None)
    for d in decls:
        match d:
            case DComment() | DBlank():
                continue
            case DStruct():
                head, c = class_parts(d.name)
                atom.defines = c
                atom.cls = head + "struct " + c + ";"
            case DFunc(f):
                if ":" not in f.name:
                    atom.defines = f.name
            case DText(t):
                atom.defines = text_defines(t)
            case DNamespace():
                pass
        break
    return atom


def atoms(ns: str, exported: bool, ds: list[Decl]) -> list[Atom]:
    """A namespace's declarations as atoms: comments and blank lines go with what follows them, and
    text lines go on until their braces close and one ends a statement (an Enum, a helper)."""
    out: list[Atom] = []
    cur: list[Decl] = []
    depth = 0
    for d in ds:
        cur.append(d)
        done = False
        match d:
            case DComment() | DBlank():
                pass
            case DText(text):
                depth += braces(text)
                t = text.strip()
                if depth <= 0 and not t.startswith("//") and (t.endswith(";") or t.endswith("}")):
                    depth = 0
                    done = True
            case _:
                done = depth <= 0
        if done:
            out.append(make_atom(ns, exported, cur))
            cur = []
    if cur:
        out.append(make_atom(ns, exported, cur))
    return out


@dataclass
class Use:
    """A name of another member's namespace, and whether a `*` follows it (a pointer: a declaration
    of its class is enough)."""

    name: str
    pointer: bool


def uses_of(ns: str, text: bytes) -> list[Use]:
    """The names of namespace ns that text uses (`::ns::Name`)."""
    pat = ("::" + ns + "::").encode("utf-8")
    n = len(text)
    out: list[Use] = []
    i = text.find(pat)
    while i >= 0:
        if i > 0 and (is_ident(text[i - 1]) or text[i - 1] == 0x3A):
            i = text.find(pat, i + 1)
            continue
        start = i + len(pat)
        j = start
        while j < n and is_ident(text[j]):
            j += 1
        e = j
        while e < n and text[e] == SPACE:
            e += 1
        if j > start:
            out.append(Use(text[start:j].decode("ascii"), e < n and text[e] == 0x2A))
        i = text.find(pat, j)
    return out


SEEN_FIRST = ["constexpr", "consteval", "auto", "decltype(auto)"]


@dataclass
class Parted:
    """An atom as what stays in its place and the definition that comes after every declaration."""

    here: list[Atom]
    last: Atom | None


def body_last(a: Atom) -> Parted:
    """An atom that defines a function an importer compiles (inline, a template or a specialisation), as
    what stays in its place, a declaration, and the definition, which comes after every declaration of
    the cycle. Where another member's class is only declared, a pointer to it is no pointer to an
    Object: C++ takes it for a bool, with no error, in snakehead::box(p) and wherever else an overload
    takes either. What C++ must see defined before its use stays: a constexpr function, one whose
    result's type its body gives."""
    if not a.decls:
        return Parted([a], None)
    d = a.decls[-1]
    match d:
        case DFunc(f):
            if any(w in SEEN_FIRST for w in words(f.prefix) + words(f.ret)):
                return Parted([a], None)
            params = [strip_default(p) for p in f.params]
            decls = a.decls[:-1]
            decls.append(DFunc(Func(f.comment, f.ret, f.name, params, f.qual, f.inits, f.body, f.src, f.prefix, f.fields)))
            definition = Atom(a.ns, a.exported, decls, a.text, None, a.cls)
            # a generic class's member function is declared in its class; a specialisation of one is not
            if is_member_definition(f) and not f.prefix.startswith("template <> "):
                return Parted([], definition)
            text = f.prefix + signature(f) + ";"
            declared: list[Decl] = [DText(text)]
            return Parted([Atom(a.ns, a.exported, declared, decl_text(declared[0]).encode("utf-8"), a.defines, a.cls)], definition)
        case _:
            return Parted([a], None)


def only_text(a: Atom) -> str | None:
    """The text of an atom that is one text line."""
    if len(a.decls) == 1:
        d = a.decls[0]
        match d:
            case DText(t):
                return t
            case _:
                pass
    return None


def part_bodies(ats: list[Atom], bodies: list[Atom]) -> list[Atom]:
    """A member's atoms without the bodies that come last, which are added to bodies."""
    texts = [only_text(a) for a in ats]
    out: list[Atom] = []
    for a in ats:
        parted = body_last(a)
        last = parted.last
        if last is None:
            out.append(a)
            continue
        bodies.append(last)
        for d in parted.here:
            if only_text(d) not in texts:  # (a specialisation may be declared already: Lowering.Decls)
                out.append(d)
    return out


def trim(ds: list[Decl]) -> list[Decl]:
    a = 0
    b = len(ds)
    while a < b and isinstance(ds[a], DBlank):
        a += 1
    while b > a and isinstance(ds[b - 1], DBlank):
        b -= 1
    return ds[a:b]


@dataclass
class Definition:
    """Where a member's name is defined: the member, the atom, whether it is a class."""

    member: int
    atom: int
    is_class: bool


@dataclass
class Need:
    """An atom that must come first: its member, its place there, the name needed of it."""

    member: int
    atom: int
    name: str


@dataclass
class CycleMember:
    """A member's namespace and its interface file (or header)."""

    ns: str
    file: File


def member_atoms(m: CycleMember) -> list[Atom]:
    out: list[Atom] = []
    for d in m.file.decls:
        match d:
            case DNamespace(name, exported, inner):
                out.extend(atoms(name, exported, inner))
            case _:
                out.append(make_atom(m.ns, False, [d]))
    return out


def order_atoms(names: str, members: list[CycleMember], per: list[list[Atom]]) -> list[Atom]:
    """The members' atoms in one order C++ accepts, a member's in its own order, the next atom taken
    from the member being emitted while it can be, else from the first member whose next atom has
    what it needs. names: the cycle's modules, for the error."""
    # the atom defining each member's name (a class's definition first)
    defs: dict[tuple[str, str], Definition] = {}
    for i, ats in enumerate(per):
        for k, a in enumerate(ats):
            if a.defines is not None:
                key = (members[i].ns, a.defines)
                old = defs.get(key)
                if a.cls is not None or old is None or not old.is_class:
                    defs[key] = Definition(i, k, a.cls is not None)

    def needs_of(i: int, a: Atom) -> list[Need]:
        out: list[Need] = []
        for m in members:
            if m.ns != members[i].ns:
                for use in uses_of(m.ns, a.text):
                    d = defs.get((m.ns, use.name))
                    if d is not None and not (d.is_class and use.pointer):
                        out.append(Need(d.member, d.atom, use.name))
        return out

    needs = [[needs_of(i, a) for a in ats] for i, ats in enumerate(per)]
    pos = [0 for _ in per]

    def ready(i: int) -> bool:
        return pos[i] < len(per[i]) and all(n.atom < pos[n.member] for n in needs[i][pos[i]])

    out: list[Atom] = []
    left = sum([len(ats) for ats in per])
    cur = 0
    while left > 0:
        if not ready(cur):
            cur = -1
            for i in range(len(per)):
                if ready(i):
                    cur = i
                    break
            if cur < 0:
                raise OrderError(no_order(names, members, per, needs, pos))
        out.append(per[cur][pos[cur]])
        pos[cur] += 1
        left -= 1
    return out


def no_order(names: str, members: list[CycleMember], per: list[list[Atom]], needs: list[list[list[Need]]], pos: list[int]) -> str:
    for i, ats in enumerate(per):
        if pos[i] < len(ats):
            for n in needs[i][pos[i]]:
                if n.atom >= pos[n.member]:
                    defines = ats[pos[i]].defines
                    what = defines if defines is not None else "a declaration"
                    return (
                        f"the modules of the import cycle ({names}) need each other's C++ definitions in no order C++ "
                        f"accepts: {members[i].ns}::{what} needs {members[n.member].ns}::{n.name} defined before it, "
                        "which needs one after it (a base class, a value field or a constant of the other module); move "
                        "one of them into a module outside the cycle"
                    )
    return ""


def merge_decls(names: str, members: list[CycleMember]) -> list[Decl]:
    """The members' declarations: the forward declarations of their classes, then their atoms, then the
    bodies of their functions (body_last)."""
    bodies: list[Atom] = []
    per = [part_bodies(member_atoms(m), bodies) for m in members]
    # consecutive pieces of one namespace and visibility share one namespace block
    blocks: list[DNamespace] = []

    def add(ns: str, exported: bool, ds: list[Decl], first: bool) -> None:
        if not first and blocks[-1].name == ns and blocks[-1].exported == exported:
            blocks[-1].decls.extend(ds)
        else:
            blocks.append(DNamespace(ns, exported, list(ds)))

    for ats in per:
        for a in ats:
            if a.cls is not None:
                add(a.ns, a.exported, [DText(a.cls)], len(blocks) == 0)
    forward = len(blocks)
    for a in order_atoms(names, members, per) + bodies:
        add(a.ns, a.exported, a.decls, len(blocks) == forward)
    out: list[Decl] = []
    for b in blocks:
        out.append(DNamespace(b.name, b.exported, trim(b.decls)))
    return out


def add_new(out: list[str], items: list[str], drop: list[str]) -> None:
    for x in items:
        if x not in out and x not in drop:
            out.append(x)


def merge(unit: str, header: list[str], names: str, drop: list[str], members: list[CycleMember]) -> File:
    """The cycle's interface unit (or its header), from its members' interface units (or headers);
    drop: the imports and local includes that name the cycle's own modules or headers."""
    includes: set[str] = set()
    local_includes: list[str] = []
    imports: list[str] = []
    for m in members:
        for i in m.file.includes:
            includes.add(i)
        add_new(local_includes, m.file.local_includes, drop)
        add_new(imports, m.file.imports, drop)
    return File(
        header,
        any(m.file.pragma_once for m in members),
        sorted(includes),
        local_includes,
        unit if any(m.file.module_name is not None for m in members) else None,
        imports,
        merge_decls(names, members),
        [n for m in members for n in m.file.names],
    )


def line_namespaces(text: str) -> list[str]:
    """The namespace each line of text (an emitted unit) is in, by line number from 1: the source map
    gives each member the records of its own namespace's lines."""
    out = [""]
    cur = ""
    for line in text.split("\n"):
        head = line.removeprefix("export ")
        if head.startswith("namespace ") and head.endswith(" {"):
            cur = head[10:-2]
            out.append(cur)
        else:
            out.append(cur)
            if line.startswith("}  // namespace "):
                cur = ""
    return out


def forwarding_module(member: str, unit: str, file: str) -> str:
    """A member's forwarding module: its name, exporting the cycle's unit."""
    return f"""// Snakehead source: {file}
//
// {member} is one module of an import cycle, whose C++ is the unit {unit}:
// this module makes {member}'s name import it.

export module {member};

export import {unit};
"""


def forwarding_header(member: str, unit: str, file: str) -> str:
    """A member's forwarding header, which includes the cycle's (the header form)."""
    return f"""// Snakehead source: {file}
//
// {member} is one module of an import cycle, whose C++ is the header {unit}.hpp.

#pragma once

#include "{unit}.hpp"
"""
