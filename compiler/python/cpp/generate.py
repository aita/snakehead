# SPDX-License-Identifier: MIT
"""A program's files from its C++ trees: what Build.generate (compiler/ocaml/src/driver/build.ml) does with
the tree and its printer after the lowering, and the source map (Lowering.Decls.source_map)."""

from __future__ import annotations

from dataclasses import dataclass, replace

from cpp.cpp import File
from cpp.cycle_unit import (
    CycleMember,
    forwarding_header,
    forwarding_module,
    line_namespaces,
    merge,
)
from cpp.emit import (
    FuncRecord,
    LambdaRecord,
    Printed,
    Record,
    StmtRecord,
    print_file,
    record_line,
)
from cpp.spelling import give, mentions, names_of
from cpp.split import entry_point, hide_closures, split, split_module
from cpp.tree_json import Cycle, Module, Program


@dataclass
class OutFile:
    name: str
    text: str


@dataclass
class Unit:
    """A module's printed files, by the end of their names; its interface when the cycle's unit is
    to hold it."""

    interface: Printed | None
    source: Printed
    cycle_part: File | None


def skip_qualifier(line: str, i: int) -> int:
    while i < len(line) and (line[i] == ":" or "a" <= line[i] <= "z"):
        i += 1
    return i


def is_thunk(line: str) -> bool:
    """Whether a line has the end of a thunk's parameters: `, [[maybe_unused]] const Any* a) -> Any {`, however its
    types are spelled (spelling.py)."""
    start = ", [[maybe_unused]] const "
    middle = "Any* a) -> "
    i = line.find(start)
    while i >= 0:
        k = skip_qualifier(line, i + len(start))
        if line.startswith(middle, k) and line.startswith(
            "Any {", skip_qualifier(line, k + len(middle))
        ):
            return True
        i = line.find(start, i + 1)
    return False


def thunk_lines(text: str) -> list[int]:
    """The lines of a generated file that hold a function value's thunk (Lowering.Dyn_conv), from 1."""
    return [i + 1 for i, line in enumerate(text.split("\n")) if is_thunk(line)]


def source_map(
    p: Program, m: Module, cpp_name: str, thunks: list[int], records: list[Record]
) -> str:
    """`file <C++ file> <Python file>`, then `<C++ line> <Python line> <Python source>` records, and
    the frame records: `f` for a function of the program, `c` for a generator's machine function,
    `l` for a guard's lambda, `g` for a generated method and for a thunk's line."""
    out = [f"file {cpp_name} {m.file}\n"]
    # the main guard's call, which no C++ line holds, under C++ line 0
    if m.guard is not None:
        out.append(f"0 {m.guard} {m.lines[m.guard - 1]}\n")
    last = -1
    k = 0
    for rec in records:
        while k < len(thunks) and thunks[k] < record_line(rec):
            out.append(after_thunk(m, thunks, k, last, record_line(rec)))
            k += 1
        match rec:
            case FuncRecord(line, end, def_line, name, machine):
                out.append(
                    f"{'c' if machine else 'f'} {line} {end} {def_line} {name}\n"
                )
            case LambdaRecord(line, end):
                out.append(f"l {line} {end}\n")
            case StmtRecord(line, id):
                if id in p.generated:
                    out.append(f"g {line}\n")
                    last = -1
                else:
                    at = m.locs.get(id)
                    if at is not None and at != last:
                        last = at
                        source = m.lines[at - 1] if 1 <= at <= len(m.lines) else ""
                        out.append(f"{line} {at} {source}\n")
    while k < len(thunks):
        out.append(after_thunk(m, thunks, k, last, 1 << 60))
        k += 1
    return "".join(out)


def after_thunk(m: Module, thunks: list[int], k: int, last: int, before: int) -> str:
    """The records of the thunk's line, which is no line of the program, and of the line after it,
    which is the statement's again."""
    n = thunks[k]
    out = f"g {n}\n"
    if last > 0 and before > n + 1 and (k + 1 == len(thunks) or thunks[k + 1] != n + 1):
        source = m.lines[last - 1] if last <= len(m.lines) else ""
        out += f"{n + 1} {last} {source}\n"
    return out


class Generator:
    def __init__(self, p: Program) -> None:
        self.p = p
        self.names = [m.name for m in p.mods]
        self.by_name = {m.name: m for m in p.mods}
        self.cycles = {c.unit: c for c in p.cycles}
        self.owner: dict[str, str] = {}
        # each module's short names, in its header and in its source
        self.spelled = {m.name: names_of(m.namespace, m.tree) for m in p.mods}
        self.all_names = [self.spelled[m.name] for m in p.mods]
        for c in p.cycles:
            for member in c.members:
                self.owner[member] = c.unit

    def namespaces(self, unit: str) -> list[str]:
        c = self.cycles.get(unit)
        members = c.members if c is not None else [unit]
        return [self.by_name[n].namespace for n in members]

    def print_interface(self, unit: str, f: File) -> Printed:
        """An interface unit, importing of the program's modules only those its text names, and
        including <cstdint> only where it names a type of it (Build.interface_cstdint)."""
        printed = print_file(f)
        within = self.namespaces(unit)
        needed: list[str] = []
        for i in f.imports:
            if (
                (i not in self.names and i not in self.cycles)
                or i == unit
                or any(mentions(within, printed.text, ns) for ns in self.namespaces(i))
            ):
                needed.append(i)
        includes = f.includes
        if not any(
            "int" + w + "_t" in printed.text
            for w in ["8", "16", "32", "64", "ptr", "max"]
        ):
            includes = [h for h in includes if h != "cstdint"]
        elif "cstdint" not in includes:  # a generator's field
            includes = sorted(set(includes + ["cstdint"]))
        if needed == f.imports and includes == f.includes:
            return printed
        return print_file(replace(f, imports=needed, includes=includes))

    def unit(self, m: Module) -> Unit:
        u = self.owner.get(m.name)
        if self.p.modules:
            if u is None:
                two = give(
                    self.all_names,
                    self.spelled[m.name],
                    split_module(m.tree, self.p.split_members),
                )
                return Unit(
                    self.print_interface(m.name, two.header),
                    print_file(two.source, True),
                    None,
                )
            two = give(self.all_names, self.spelled[m.name], split_module(m.tree, True))
            inside = self.cycles[u].members + [u]
            source = two.source
            source = replace(
                source,
                module_name=u,
                imports=[i for i in source.imports if i not in inside],
            )
            return Unit(None, print_file(source, True), two.header)
        if u is None:
            two = hide_closures(
                split(
                    m.tree,
                    self.p.split_members,
                    m.name + ".hpp",
                    [i + ".hpp" for i in m.imports],
                    m.closure,
                )
            )
            two = give(self.all_names, self.spelled[m.name], two)
            return Unit(
                print_file(with_cstdint(two.header)), print_file(two.source), None
            )
        c = self.cycles[u]
        imports = [i + ".hpp" for i in m.imports if i not in c.members]
        two = give(
            self.all_names,
            self.spelled[m.name],
            split(m.tree, True, u + ".hpp", imports, c.closure),
        )
        return Unit(None, print_file(two.source), with_cstdint(two.header))

    def cycle_unit(self, c: Cycle, units: dict[str, Unit]) -> Printed:
        """A cycle's unit: its members' interfaces (or headers) merged."""
        modules = self.p.modules
        files = ", ".join([self.by_name[n].file for n in c.members])
        header = [
            "Snakehead source: " + files,
            "",
            "Generated by Snakehead: the C++ of the import cycle of the modules "
            + ", ".join(c.members)
            + ",",
            "one unit for them all (each in its own namespace), since C++ cannot import in a cycle. Each module",
            "keeps its name through a forwarding "
            + ("module" if modules else "header")
            + ", and its bodies in its own "
            + ("implementation unit." if modules else "source."),
        ]
        drop = [c.unit, c.unit + ".hpp"] + c.members + [n + ".hpp" for n in c.members]
        parts: list[CycleMember] = []
        for n in c.members:
            part = units[n].cycle_part
            if part is not None:
                parts.append(CycleMember(self.by_name[n].namespace, part))
        f = merge(c.unit, header, files, drop, parts)
        return self.print_interface(c.unit, f) if modules else print_file(f)

    def files(self) -> list[OutFile]:
        """The files `snakehead cpp` writes: each unit's, the entry point, the source map."""
        p = self.p
        interface_end = ".cppm" if p.modules else ".hpp"
        source_end = ".impl.cpp" if p.modules else ".cpp"
        units = {m.name: self.unit(m) for m in p.mods}
        cycle_units = {c.unit: self.cycle_unit(c, units) for c in p.cycles}
        out: list[OutFile] = []
        for n in p.order:
            if n in cycle_units:
                out.append(OutFile(n + interface_end, cycle_units[n].text))
                continue
            u = units[n]
            m = self.by_name[n]
            if u.interface is not None:
                out.append(OutFile(n + interface_end, u.interface.text))
            elif p.modules:
                out.append(
                    OutFile(
                        n + interface_end, forwarding_module(n, self.owner[n], m.file)
                    )
                )
            else:
                out.append(
                    OutFile(
                        n + interface_end, forwarding_header(n, self.owner[n], m.file)
                    )
                )
            out.append(OutFile(n + source_end, u.source.text))
        for m in p.mods:
            if m.main is not None:
                main = (
                    m.main
                    if p.modules
                    else entry_point(
                        m.main, p.root + ".hpp", self.by_name[p.root].closure
                    )
                )
                out.append(OutFile(p.name + "_main.cpp", print_file(main).text))
        # one source map: a `file` section per generated file; a cycle's unit has one per module
        sections = ["snakehead-sourcemap 1\n"]
        for m in p.mods:
            u = units[m.name]
            if u.interface is not None:
                sections.append(
                    source_map(
                        p,
                        m,
                        m.name + interface_end,
                        thunk_lines(u.interface.text),
                        u.interface.records,
                    )
                )
            sections.append(
                source_map(
                    p,
                    m,
                    m.name + source_end,
                    thunk_lines(u.source.text),
                    u.source.records,
                )
            )
        for c in p.cycles:
            printed = cycle_units[c.unit]
            spaces = line_namespaces(printed.text)
            for n in c.members:
                m = self.by_name[n]
                own = [
                    r for r in printed.records if spaces[record_line(r)] == m.namespace
                ]
                thunks = [
                    n
                    for n in thunk_lines(printed.text)
                    if n < len(spaces) and spaces[n] == m.namespace
                ]
                sections.append(source_map(p, m, c.unit + interface_end, thunks, own))
        out.append(OutFile(p.name + ".snkmap", "".join(sections)))
        return out


def with_cstdint(f: File) -> File:
    """The header form's header always includes <cstdint>, so that a body's edit cannot add it."""
    return replace(f, includes=sorted(set(f.includes + ["cstdint"])))
