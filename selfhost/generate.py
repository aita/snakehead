# SPDX-License-Identifier: MIT
"""A program's files from its C++ trees: what Build.generate (compiler/lib/driver/build.ml) does with
the tree and its printer after the lowering, and the source map (Lowering.Decls.source_map)."""

from __future__ import annotations

from dataclasses import dataclass, replace

from cpp import File
from cycle_unit import CycleMember, forwarding_header, forwarding_module, line_namespaces, merge
from emit import FuncRecord, LambdaRecord, Printed, Record, StmtRecord, print_file, record_line
from split import entry_point, split, split_module
from tree_json import Cycle, Module, Program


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


def source_map(p: Program, m: Module, cpp_name: str, records: list[Record]) -> str:
    """`file <C++ file> <Python file>`, then `<C++ line> <Python line> <Python source>` records, and
    the frame records: `f` for a function of the program, `c` for a generator's machine function,
    `l` for a guard's lambda, `g` for a generated method."""
    out = [f"file {cpp_name} {m.file}\n"]
    # the main guard's call, which no C++ line holds, under C++ line 0
    if m.guard is not None:
        out.append(f"0 {m.guard} {m.lines[m.guard - 1]}\n")
    last = -1
    for rec in records:
        match rec:
            case FuncRecord(line, end, def_line, name, machine):
                out.append(f"{'c' if machine else 'f'} {line} {end} {def_line} {name}\n")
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
    return "".join(out)


class Generator:
    def __init__(self, p: Program) -> None:
        self.p = p
        self.names = [m.name for m in p.mods]
        self.by_name = {m.name: m for m in p.mods}
        self.cycles = {c.unit: c for c in p.cycles}
        self.owner: dict[str, str] = {}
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
        needed: list[str] = []
        for i in f.imports:
            if (
                (i not in self.names and i not in self.cycles)
                or i == unit
                or any("::" + ns + "::" in printed.text for ns in self.namespaces(i))
            ):
                needed.append(i)
        includes = f.includes
        if not any("int" + w + "_t" in printed.text for w in ["8", "16", "32", "64", "ptr", "max"]):
            includes = [h for h in includes if h != "cstdint"]
        elif "cstdint" not in includes:   # a generator's field
            includes = sorted(set(includes + ["cstdint"]))
        if needed == f.imports and includes == f.includes:
            return printed
        return print_file(replace(f, imports=needed, includes=includes))

    def unit(self, m: Module) -> Unit:
        u = self.owner.get(m.name)
        if self.p.modules:
            if u is None:
                two = split_module(m.tree, self.p.split_members)
                return Unit(self.print_interface(m.name, two.header), print_file(two.source, True), None)
            two = split_module(m.tree, True)
            inside = self.cycles[u].members + [u]
            source = two.source
            source = replace(source, module_name=u, imports=[i for i in source.imports if i not in inside])
            return Unit(None, print_file(source, True), two.header)
        if u is None:
            two = split(m.tree, self.p.split_members, m.name + ".hpp", [i + ".hpp" for i in m.imports], m.closure)
            return Unit(print_file(with_cstdint(two.header)), print_file(two.source), None)
        c = self.cycles[u]
        imports = [i + ".hpp" for i in m.imports if i not in c.members]
        two = split(m.tree, True, u + ".hpp", imports, c.closure)
        return Unit(None, print_file(two.source), with_cstdint(two.header))

    def cycle_unit(self, c: Cycle, units: dict[str, Unit]) -> Printed:
        """A cycle's unit: its members' interfaces (or headers) merged."""
        modules = self.p.modules
        files = ", ".join([self.by_name[n].file for n in c.members])
        header = [
            "Snakehead source: " + files,
            "",
            "Generated by Snakehead: the C++ of the import cycle of the modules " + ", ".join(c.members) + ",",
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
                out.append(OutFile(n + interface_end, forwarding_module(n, self.owner[n], m.file)))
            else:
                out.append(OutFile(n + interface_end, forwarding_header(n, self.owner[n], m.file)))
            out.append(OutFile(n + source_end, u.source.text))
        for m in p.mods:
            if m.main is not None:
                main = m.main if p.modules else entry_point(m.main, p.root + ".hpp", self.by_name[p.root].closure)
                out.append(OutFile(p.name + "_main.cpp", print_file(main).text))
        # one source map: a `file` section per generated file; a cycle's unit has one per module
        sections = ["snakehead-sourcemap 1\n"]
        for m in p.mods:
            u = units[m.name]
            if u.interface is not None:
                sections.append(source_map(p, m, m.name + interface_end, u.interface.records))
            sections.append(source_map(p, m, m.name + source_end, u.source.records))
        for c in p.cycles:
            printed = cycle_units[c.unit]
            spaces = line_namespaces(printed.text)
            for n in c.members:
                m = self.by_name[n]
                own = [r for r in printed.records if spaces[record_line(r)] == m.namespace]
                sections.append(source_map(p, m, c.unit + interface_end, own))
        out.append(OutFile(p.name + ".snkmap", "".join(sections)))
        return out


def with_cstdint(f: File) -> File:
    """The header form's header always includes <cstdint>, so that a body's edit cannot add it."""
    return replace(f, includes=sorted(set(f.includes + ["cstdint"])))
