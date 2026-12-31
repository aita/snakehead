# SPDX-License-Identifier: MIT
"""The header form and the module form's two units (compiler/ocaml/src/cpp/split.ml): a module's C++ as
an ordinary header and source, or as a module interface unit and an implementation unit.

The header holds what a file including it compiles or names: the headers, then the namespace with
its classes, Enums, constants, inline functions, templates, and a declaration of each other
function. The source includes the header and holds what must be defined once: the bodies of the
functions that are not inline, constexpr or templates, and the descriptors and collector types of
the heap classes."""

from __future__ import annotations

from dataclasses import dataclass, field, replace

from cpp.cpp import (
    DBlank,
    DComment,
    Decl,
    DFunc,
    DNamespace,
    DStruct,
    DText,
    File,
    Func,
    Member,
    MFunc,
    MText,
)
from cpp.emit import comment_line, signature
from cpp.spelling import TwoFiles, of_decls


class SplitError(Exception):
    """A tree the split cannot read: the compiler's bug."""


def words(s: str) -> list[str]:
    return s.split(" ")


def nonempty_words(s: str) -> list[str]:
    return [w for w in s.split(" ") if w != ""]


COPIED_WORDS = ["inline", "constexpr", "consteval", "template"]


def copied(f: Func) -> bool:
    """A namespace-scope function a file using it compiles a copy of: it stays in the header (and,
    with modules, in the interface an importer reads)."""
    return any(
        w in COPIED_WORDS or w.startswith("template<")
        for w in words(f.prefix) + words(f.ret)
    )


def strip_default(p: str) -> str:
    """A parameter without its default argument (the declaration in the header has it, and a
    definition may not repeat it): "T x = 3" is "T x"."""
    i = 0
    quote = False
    while i + 3 <= len(p):
        c = p[i]
        if quote:
            if c == "\\":
                i += 1
            elif c == '"':
                quote = False
        elif c == '"':
            quote = True
        elif p.startswith(" = ", i):
            return p[:i]
        i += 1
    return p


def is_member_definition(f: Func) -> bool:
    """A member function defined after its class (`Cls::f`): declared in the class already."""
    return "::" in f.name


def is_class_template_member_specialization(f: Func) -> bool:
    """A full explicit specialisation (`template <> inline`, `template <> template <> inline`: no
    template parameter left) of a member function of a class template, named with the class's type
    arguments (`Box<snakehead::Int>::twice`)."""
    ws = nonempty_words(f.prefix)
    if "<>" not in ws or not all(
        w == "template" or w == "<>" or w == "inline" for w in ws
    ):
        return False
    # the last `::` outside angle brackets (`double_<snakehead::Int>` has none)
    name = f.name
    depth = 0
    found = -1
    i = 0
    while i < len(name):
        c = name[i]
        if c == "<":
            depth += 1
        elif c == ">":
            depth -= 1
        elif depth == 0 and name.startswith("::", i):
            found = i
            i += 1
        i += 1
    return found >= 0 and "<" in name[:found]


def without_specialization_prefix(t: str) -> str:
    return t.removeprefix("template <> ")


def is_gc_type_definition(t: str) -> bool:
    return without_specialization_prefix(t).startswith("const snakehead::GcType ")


def is_descriptor_definition(t: str) -> bool:
    return without_specialization_prefix(t).startswith("const snakehead::Descriptor ")


def is_str_registration(t: str) -> bool:
    """An exception class's registration of its own __str__ or __repr__ (it has internal linkage)."""
    return t.startswith("static const bool ") and (
        "_str_registered_ = snakehead::register_exception_str" in t
        or "_repr_registered_ = snakehead::register_exception_repr" in t
        or "_str_registered_ = snakehead::register_object_str" in t
        or "_repr_registered_ = snakehead::register_object_repr" in t
    )


def is_dynamic_table(t: str) -> bool:
    """The names of a class for dynamic code (Lowering.Dyn_tables), which start with this comment and end with their
    registration: nothing else names them, so they are the source's, and no importer compiles them again."""
    return (
        t.startswith("// the names of class ")
        and " for dynamic code (snakehead::dyn::ClassTable)" in t
    )


def own_table(t: str) -> str:
    return "\n".join(
        [
            "static" + ln[6:]
            if ln.startswith(("inline const ", "inline snakehead::dyn::PickledClass "))
            else ln
            for ln in t.split("\n")
        ]
    )


def goes_to_source(t: str) -> bool:
    """A text defined once, in the source: a heap class's collector type and descriptor (unless the
    class is a template), snakehead.ffi's libraries and symbols, a module's record for a host, a class's registration
    of its text."""
    return (
        is_gc_type_definition(t)
        or is_descriptor_definition(t)
        or t.startswith("void* const ffi_")
        or t.startswith(
            "// The module's public functions and classes by name, for a host"
        )
        or (t.startswith('extern "C" ') and "(*const snakehead_ffi_" in t)
        or is_str_registration(t)
    )


def trim(ds: list[Decl]) -> list[Decl]:
    """Without blank lines at the ends, and one where there were several."""
    out: list[Decl] = []
    blank = False
    for d in ds:
        if isinstance(d, DBlank):
            blank = True
        else:
            if blank and out:
                out.append(DBlank())
            blank = False
            out.append(d)
    return out


def is_template_struct(name: str) -> bool:
    """A template (a generic class): an importer instantiates it, so its member functions stay in
    the header or the interface (split_template_struct)."""
    return name.startswith("template")


def drop_words(drop: list[str], s: str) -> str:
    return " ".join([w for w in nonempty_words(s) if w not in drop])


def member_definition(cls: str, f: Func) -> Func:
    """What a member function's out-of-line definition (`Cls::f`) keeps of its declaration: no
    `virtual`, `explicit`, `static`, `override` or `final`, no default arguments."""
    prefix = drop_words(["virtual", "explicit", "static"], f.prefix)
    qual = drop_words(["override", "final"], f.qual)
    return replace(
        f,
        name=cls + "::" + f.name,
        params=[strip_default(p) for p in f.params],
        prefix=prefix + " " if prefix != "" else "",
        qual=" " + qual if qual != "" else "",
    )


def member_declaration(f: Func) -> list[Member]:
    """A member function's declaration in its class: its comment (the Python line and signature),
    then the declaration with its defaults."""
    out: list[Member] = [MText(comment_line(line)) for line in f.comment]
    out.append(MText(f.prefix + signature(f) + ";"))
    return out


@dataclass
class Parts:
    """What a declaration leaves in the header (or the interface unit), and what it puts in the
    source (or the implementation unit)."""

    header: list[Decl] = field(default_factory=list)
    source: list[Decl] = field(default_factory=list)


def move_members(d: DStruct, cls: str, head: str, moved: list[Decl]) -> DStruct:
    """d with its member functions declared only, each function's definition added to moved, after
    head (a template's). A function that is a template, inline or constexpr stays."""
    members: list[Member] = []
    for m in d.members:
        match m:
            case MFunc(f) if not copied(f):
                definition = member_definition(cls, f)
                if head != "":
                    definition.prefix = head + " " + definition.prefix
                moved.append(DBlank())
                moved.append(DFunc(definition))
                members.extend(member_declaration(f))
            case _:
                members.append(m)
    return replace(d, members=members)


def split_struct(d: DStruct) -> Parts:
    """A class's member functions move out of it (declared in the class, defined in the source or
    the implementation unit): a method's body is then compiled by its module alone, and an edit of
    it leaves the header (or the interface) unchanged."""
    moved: list[Decl] = []
    # "values final": the class's name is its first word
    declared = move_members(d, words(d.name)[0], "", moved)
    return Parts([declared], moved)


def template_arguments(head: str) -> str:
    """A template's head and the arguments that name its class: "template <class T, Concept U>"
    gives "T, U" ("class... Ts" gives "Ts...")."""
    a = head.find("<")
    b = head.rfind(">")
    inner = head[a + 1 : b] if 0 <= a < b else ""
    out: list[str] = []
    for p in inner.split(","):
        ws = nonempty_words(p.strip())
        if not ws:
            out.append("")
        elif any(w.endswith("...") for w in ws):
            out.append(ws[-1] + "...")
        else:
            out.append(ws[-1])
    return ", ".join(out)


def split_template_struct(d: DStruct) -> Parts:
    """A generic class's member functions move out of it too, but stay beside it (in the header, or
    the interface), since an importer instantiates them: `template <class T> R C<T>::f(...)`
    after the class. Defined in their class they are implicitly inline, and MSVC's dev build inlines
    them without writing an inline-frame record."""
    k = d.name.index(">")
    head = d.name[: k + 1]
    # the head is read back from the class's name: parameters of a class, a pack or a concept
    # without arguments only. A default argument, a concept with arguments or a requires clause is
    # never emitted; were one emitted, the split must not misread it.
    inner = head[:-1]
    after = d.name[k + 1 :].strip()
    if (
        "=" in inner
        or "(" in inner
        or inner.count("<") > 1
        or words(after)[0] == "requires"
    ):
        raise SplitError("internal error: a template head split cannot read: " + d.name)
    cls = words(after)[0]
    # a partial specialisation (`template <class U> struct C<Int, U>`) names its class with its own
    # arguments, up to the last `>` (they may hold spaces after commas)
    if "<" in cls:
        cls = after[: after.rindex(">") + 1]
    else:
        cls = cls + "<" + template_arguments(head) + ">"
    moved: list[Decl] = []
    declared = move_members(d, cls, head, moved)
    if moved:
        moved.append(DBlank())
    out: list[Decl] = [declared]
    out.extend(moved)
    return Parts(out)


def split_specialization_struct(d: DStruct) -> Parts:
    """An explicit specialisation of a class template (`template <> struct C<Int>`, of a constrained
    generic generator): an ordinary class definition, not a template, so its member functions move
    out of it as a normal class's do, named `C<Int>::f`."""
    after = without_specialization_prefix(d.name).strip()
    # the class is the name with its type arguments; those may hold spaces after commas
    # (`C<Int, double>`), so take up to the last `>` rather than the first word
    k = after.rfind(">")
    cls = after[: k + 1].strip() if k >= 0 else after
    moved: list[Decl] = []
    declared = move_members(d, cls, "", moved)
    return Parts([declared], moved)


def out_of_class(d: Decl) -> Parts:
    """d with its classes' member functions declared only (not a generic class's), and their definitions."""
    match d:
        case DStruct() if not is_template_struct(d.name):
            return split_struct(d)
        case DStruct() if d.name.startswith("template <> "):
            return split_specialization_struct(d)
        case DNamespace(name, exported, ds):
            header: list[Decl] = []
            moved: list[Decl] = []
            for x in ds:
                parts = out_of_class(x)
                header.extend(parts.header)
                moved.extend(parts.source)
            return Parts(
                [DNamespace(name, exported, header)],
                [DNamespace(name, exported, trim(moved))] if moved else [],
            )
        case _:
            return Parts([d])


def inline_decl(d: Decl) -> Decl:
    match d:
        case DFunc(f):
            return DFunc(replace(f, prefix="inline " + f.prefix))
        case _:
            return d


def inline_members(decls: list[Decl]) -> list[Decl]:
    """A header whose classes' member functions stay in it (a release build without link-time
    optimisation, which then still inlines a method into other modules): each one inline, but after the
    last declaration and not in its class, since a body may make a generator or a closure whose struct
    comes after the class. A generic class keeps them inside."""
    out: list[Decl] = []
    blocks: list[DNamespace] = []
    for d in decls:
        parts = out_of_class(d)
        out.extend(parts.header)
        for m in parts.source:
            match m:
                case DNamespace(name, exported, ds):
                    if blocks and blocks[-1].name == name:
                        last = blocks[-1]
                        blocks[-1] = DNamespace(
                            name, last.exported, last.decls + [DBlank()] + ds
                        )
                    else:
                        blocks.append(m)
                case _:
                    pass
    if blocks:
        out.append(DBlank())
    for b in blocks:
        out.append(DNamespace(b.name, b.exported, [inline_decl(x) for x in b.decls]))
    return out


def split_decl(d: Decl, members: bool, templates: bool) -> Parts:
    """What a declaration leaves in the header, and what it puts in the source. With members False
    a class keeps its member functions (inline_members has moved them). templates: the same for the
    generic classes."""
    match d:
        case DFunc(f):
            if copied(f):
                return Parts([d])
            if is_member_definition(f):
                return Parts([], [DBlank(), d])
            # the declaration keeps the comment (the Python line and signature) and the defaults
            return Parts(
                [DComment(f.comment), DText(f.prefix + signature(f) + ";")],
                [
                    DBlank(),
                    DFunc(replace(f, params=[strip_default(p) for p in f.params])),
                ],
            )
        case DText(t):
            if is_gc_type_definition(t):
                return Parts([], [DBlank(), d])
            if goes_to_source(t):
                return Parts([], [d])
            if is_dynamic_table(t):
                return Parts([], [DBlank(), DText(own_table(t))])
            if t.startswith("constexpr "):
                return Parts([DText("inline " + t)])
            return Parts([d])
        case DStruct():
            if members and not is_template_struct(d.name):
                return split_struct(d)
            if members and d.name.startswith("template <> "):
                return split_specialization_struct(d)
            if templates and d.name.startswith("template <"):
                return split_template_struct(d)
            return Parts([d])
        case DNamespace(name, _, ds):
            return in_namespace(
                name, False, [split_decl(x, members, templates) for x in ds]
            )
        case _:
            return Parts([d])


def join(parts: list[Parts]) -> Parts:
    out = Parts()
    for p in parts:
        out.header.extend(p.header)
        out.source.extend(p.source)
    return out


def in_namespace(name: str, exported: bool, parts: list[Parts]) -> Parts:
    """The two parts of a namespace's declarations, each in the namespace; none where it is empty."""
    all_ = join(parts)
    hs = trim(all_.header)
    ss = trim(all_.source)
    out = Parts()
    if hs:
        out.header.append(DNamespace(name, exported, hs))
    if ss:
        out.source.append(DNamespace(name, False, ss))
    return out


def is_table(d: Decl) -> bool:
    """What the collector and reflection read of the classes, and no line of the program's: a source
    has it at its end."""
    match d:
        case DText(t):
            return not t.startswith("template") and (
                is_gc_type_definition(t)
                or is_descriptor_definition(t)
                or is_str_registration(t)
                or is_dynamic_table(t)
            )
        case DFunc(f):
            return f.prefix == "" and f.name.endswith("::trace_fields")
        case _:
            return False


def tables_last(ds: list[Decl]) -> list[Decl]:
    tables: list[Decl] = []
    last = -1
    for i, d in enumerate(ds):
        match d:
            case DNamespace(_, _, inner):
                last = i
                for x in inner:
                    if is_table(x):
                        # (one blank line before each class's)
                        if isinstance(x, DFunc):
                            tables.extend([DBlank(), x, DBlank()])
                        else:
                            tables.append(x)
            case _:
                pass
    if not tables:
        return ds
    title: list[Decl] = [
        DBlank(),
        DComment(
            ["---- The classes' tables: for the collector and for reflection ----"]
        ),
        DBlank(),
    ]
    out: list[Decl] = []
    for i, d in enumerate(ds):
        match d:
            case DNamespace(name, exported, inner):
                own = [x for x in inner if not is_table(x)]
                own = trim(own + title + tables) if i == last else trim(own)
                if own:
                    out.append(DNamespace(name, exported, own))
            case _:
                out.append(d)
    return out


def split(
    f: File, members: bool, header_name: str, imports: list[str], closure: list[str]
) -> TwoFiles:
    """f, a module's C++ (its module form), as its header and its source. header_name is the header's
    file name; imports are the headers of the program's modules it imports, and closure those of its
    whole import closure, each after the ones it includes: the source includes them all before its
    own header, so that includes nest two deep, not as deep as the chain of imports."""
    parts = join(
        [
            split_decl(d, members, members)
            for d in (f.decls if members else inline_members(f.decls))
        ]
    )
    header = replace(
        f,
        pragma_once=True,
        module_name=None,
        imports=[],
        local_includes=["snakehead/snakehead.hpp"] + f.local_includes + imports,
        decls=parts.header,
    )
    source = File(
        f.header,
        False,
        [],
        closure + [header_name],
        None,
        [],
        tables_last(parts.source),
        [],
    )
    return TwoFiles(header, source)


# -- the module form: interface and implementation units ----------------------------------------


def split_module_decl(d: Decl, templates: bool) -> Parts:
    """What a declaration leaves in the module interface unit, and what it puts in the
    implementation unit: as split_decl, except that constants stay as they are and the namespaces
    keep whether they are exported.

    An explicit specialisation of a class template's member function is declared in the interface,
    where it was defined, and defined once, without `inline`, in the implementation unit."""
    match d:
        case DText(t) if t.startswith("constexpr "):
            return Parts([d])
        case DFunc(f) if templates and is_class_template_member_specialization(f):
            prefix = drop_words(["inline"], f.prefix) + " "
            return Parts(
                [DComment(f.comment), DText(prefix + signature(f) + ";")],
                [DBlank(), DFunc(replace(f, prefix=prefix))],
            )
        case DNamespace(name, exported, ds):
            return in_namespace(
                name, exported, [split_module_decl(x, templates) for x in ds]
            )
        case _:
            return split_decl(d, True, templates)


def split_module(f: File, templates: bool) -> TwoFiles:
    """f, a module's C++ as one module interface unit, as its interface unit (`export module m;`: the
    declarations, what importers read from its BMI) and its implementation unit (`module m;`: the
    bodies, which no importer reads), which repeats the interface's headers and imports."""
    parts = join([split_module_decl(d, templates) for d in f.decls])
    return TwoFiles(
        replace(f, decls=parts.header), replace(f, decls=tables_last(parts.source))
    )


def entry_point(f: File, header_name: str, closure: list[str]) -> File:
    """The generated entry point, which includes the first module's header instead of importing the
    modules, after the headers of its import closure."""
    first = f.header[0] if f.header else ""
    k = first.find(")")
    if k >= 0:
        first = first[: k + 1] + "."
    return replace(
        f, header=[first], imports=[], local_includes=closure + [header_name]
    )


# -- what a header need not say -----------------------------------------------------------------


def is_closure_name(name: str) -> bool:
    """A closure's struct: <function>_closure_<n>."""
    k = name.rfind("_")
    if k < 0 or k + 1 == len(name) or not name[:k].endswith("_closure"):
        return False
    if not all("0" <= c <= "9" for c in name[k + 1 :]):
        return False
    return all(
        "a" <= c <= "z" or "A" <= c <= "Z" or "0" <= c <= "9" or c == "_" for c in name
    )


def is_closure_struct(d: Decl) -> bool:
    match d:
        case DStruct(name=name):
            return is_closure_name(name)
        case _:
            return False


@dataclass
class Closure:
    ns: str
    name: str
    decl: Decl
    words: set[str]


def reached_name(w: str, closures: dict[str, Closure], got: set[str]) -> None:
    if w in closures and w not in got:
        got.add(w)
        for x in closures[w].words:
            reached_name(x, closures, got)


def reached(ds: list[Decl], closures: dict[str, Closure], got: set[str]) -> None:
    """The closures that these declarations name, and those that these name."""
    for d in ds:
        match d:
            case DNamespace(_, _, inner):
                reached(inner, closures, got)
            case _:
                if not is_closure_struct(d):
                    for w in of_decls([d], True).free:
                        reached_name(w, closures, got)


def without(ds: list[Decl], hidden: set[str]) -> list[Decl]:
    """The declarations but for the hidden closures' structs, and no two blank lines after each other."""
    out: list[Decl] = []
    blank = False
    for d in ds:
        match d:
            case DNamespace(n, e, inner):
                out.append(DNamespace(n, e, without(inner, hidden)))
                blank = False
            case DStruct(name=name) if name in hidden:
                pass
            case DBlank():
                if not blank:
                    out.append(d)
                blank = True
            case _:
                out.append(d)
                blank = False
    return out


def hide_closures(two: TwoFiles) -> TwoFiles:
    """The structs of the closures that nothing else in the header names go to the source, where it names them (or names one
    that does): only the functions that make a closure know it, and every module that imports this one read them all, half
    of the text of a large program's headers."""
    closures: dict[str, Closure] = {}
    for d in two.header.decls:
        match d:
            case DNamespace(ns, _, inner):
                for x in inner:
                    match x:
                        case DStruct(name=name) if is_closure_name(name):
                            closures[name] = Closure(
                                ns, name, x, of_decls([x], True).free
                            )
                        case _:
                            pass
            case _:
                pass
    if len(closures) == 0:
        return two
    public: set[str] = set()
    reached(two.header.decls, closures, public)
    named: set[str] = set()
    reached(two.source.decls, closures, named)
    header = replace(two.header, decls=[])
    outside: list[Decl] = []
    hidden = {n for n in closures if n not in public}
    # (what stands outside the namespaces stays as it is)
    for d in two.header.decls:
        match d:
            case DNamespace(n, e, inner):
                outside.append(DNamespace(n, e, without(inner, hidden)))
            case _:
                outside.append(d)
    header = replace(header, decls=outside)
    mine: list[Decl] = []
    of = ""
    for c in closures.values():
        if c.name in named and c.name in hidden:
            if len(mine) == 0:
                of = c.ns
            mine.append(c.decl)
            mine.append(DBlank())
    if len(mine) == 0:
        return TwoFiles(header, two.source)
    first: list[Decl] = [DNamespace(of, False, mine)]
    return TwoFiles(header, replace(two.source, decls=first + two.source.decls))
