# SPDX-License-Identifier: MIT
"""Takes a large OCaml module of the compiler apart, by a plan that says which definition goes to which file.

    python tools/ocaml_split/split.py tools/ocaml_split/check.plan        # after `dune build`

The text of the definitions is not changed: a `let rec ... and ...` becomes as many groups as its calls make, in an order
in which each comes after what it uses, with its comments. So where the module changed on another branch, take that
branch's file, build, and run this again, in place of resolving conflicts. README.md says what a plan holds."""
from __future__ import annotations

import json
import re
import subprocess
import sys
import tempfile
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
HERE = Path(__file__).resolve().parent
sys.setrecursionlimit(20000)


@dataclass
class Definition:
    key: str             # its name, or for what has none (a type, an exception, `let () =`) its first words
    item: int
    recursive: bool
    text: str            # with the comments above it
    uses: list[str]
    makes: list[str]     # types, constructors, fields, exceptions and modules
    types: list[str]
    after: str           # the definition before it, where no empty line is between them
    home: str = ""


@dataclass
class File:
    name: str
    header: list[str] = field(default_factory=list)   # until the first definition
    wanted: list[str] = field(default_factory=list)


@dataclass
class Plan:
    source: Path
    files: list[File]                     # each uses only those before it
    rest: str                             # the file that gets what the plan does not name
    forward: set[str]                     # called through a reference: no dependency
    edits: list[tuple[str, str, str]]     # definition, old text, new text
    drop: list[str]                       # comments that said what the files now say
    gone: set[str]                        # definitions that the files' headers have
    facade: bool = False                  # the rest's file includes the others: nothing changes for who uses the module


def read_plan(path: Path) -> Plan:
    plan = Plan(Path(), [], "", set(), [], [], set())
    lines = path.read_text(encoding="utf-8").split("\n")
    i = 0
    while i < len(lines):
        word, _, rest = lines[i].partition(" ")
        i += 1
        if word == "source":
            plan.source = ROOT / rest
        elif word == "rest":
            plan.rest = rest
        elif word == "facade":
            plan.facade = True
        elif word == "forward":
            plan.forward |= set(rest.split())
        elif word == "drop":
            plan.drop.append(rest)
        elif word == "gone":
            plan.gone |= set(re.findall(r"`[^`]*`|\S+", rest))
        elif word == "file":
            plan.files.append(File(rest))
            while lines[i] != "--":
                plan.files[-1].header.append(lines[i])
                i += 1
            i += 1
        elif word == "edit":
            at = lines.index("==", i)
            end = lines.index("--", at)
            plan.edits.append((rest, "\n".join(lines[i:at]), "\n".join(lines[at + 1:end])))
            i = end + 1
        elif word.startswith("#") or not word:
            pass
        else:
            plan.files[-1].wanted += re.findall(r"`[^`]*`|\S+", lines[i - 1])
    return plan


def comment_end(text: str, at: int) -> int:
    """After the comment that starts at `at`"""
    depth = 0
    for m in re.compile(r"\(\*|\*\)").finditer(text, at):
        depth += 1 if m.group() == "(*" else -1
        if depth == 0:
            return m.end()
    raise ValueError(f"a comment has no end: {text[at:at + 60]}")


def without_comments(text: str) -> str:
    """From the first word that is no comment"""
    at = 0
    while True:
        at += len(text[at:]) - len(text[at:].lstrip())
        if not text.startswith("(*", at):
            return text[at:]
        at = comment_end(text, at)


def definitions(source: Path) -> list[Definition]:
    module = source.stem[0].upper() + source.stem[1:]
    built = ROOT / "_build" / "default" / source.parent.relative_to(ROOT)
    cmt = next(p for p in built.glob(".*objs/byte/*.cmt") if p.stem.split("__")[-1] in (module, source.stem))
    with tempfile.TemporaryDirectory() as tmp:
        (Path(tmp) / "uses.ml").write_bytes((HERE / "uses.ml").read_bytes())
        subprocess.run(["ocamlfind", "ocamlopt", "-w", "-a", "-package", "compiler-libs.common", "-linkpkg", "uses.ml", "-o", "uses"], cwd=tmp, check=True)
        found = json.loads(subprocess.run([f"{tmp}/uses", cmt], check=True, capture_output=True, text=True).stdout)[:-1]
    code = source.read_bytes()
    out: list[Definition] = []
    at = 0
    for d in found:
        end = d["end"]
        # (a comment on the definition's last line is its own)
        line = code[end:code.index(b"\n", end)].decode() if b"\n" in code[end:] else code[end:].decode()
        if line.strip().startswith("(*"):
            rest = code[end:].decode()
            end += len(rest[:comment_end(rest, rest.index("(*"))].encode())
        text = code[at:end].decode()
        close = bool(out) and not text.startswith("\n\n")
        text = text.strip("\n")
        at = end
        first = " ".join(without_comments(text).split())
        out.append(Definition(d["name"] or f"`{first[:60].strip()}`", d["item"], d["rec"], text, d["uses"], d["makes"], d["types"], out[-1].key if close else ""))
    if code[at:].strip():
        raise ValueError("there is more after the last definition")
    return out


def groups(defs: list[Definition], forward: set[str]) -> list[list[Definition]]:
    """Those that use one another, each group after what it uses; otherwise as they were"""
    by_name = {d.key: d for d in defs}   # (the last of a name; the plan's files hold no two of one)
    index: dict[int, int] = {}
    low: dict[int, int] = {}
    stack: list[Definition] = []
    out: list[list[Definition]] = []

    def visit(d: Definition) -> None:
        index[id(d)] = low[id(d)] = len(index)
        stack.append(d)
        for name in d.uses:
            to = by_name.get(name)
            if to is None or name in forward:
                continue
            if id(to) not in index:
                visit(to)
                low[id(d)] = min(low[id(d)], low[id(to)])
            elif any(x is to for x in stack):
                low[id(d)] = min(low[id(d)], index[id(to)])
        if low[id(d)] == index[id(d)]:
            at = next(i for i, x in enumerate(stack) if x is d)
            out.append(sorted(stack[at:], key=defs.index))
            del stack[at:]

    for d in defs:
        if id(d) not in index:
            visit(d)
    return out


def written(group: list[Definition]) -> str:
    """A group's text, with the words that it begins its definitions with now"""
    parts = []
    for i, d in enumerate(group):
        code = without_comments(d.text)
        above = d.text[:len(d.text) - len(code)]
        begins = re.match(r"(let rec|let|and)\b", code)
        if begins and not d.key.startswith("`"):
            recursive = d.recursive and (len(group) > 1 or d.key in d.uses)
            code = ("and" if i else "let rec" if recursive else "let") + code[begins.end():]
        parts.append(above + code)
    return "\n\n".join(parts)


def laid_out(parts: list[list[Definition]]) -> str:
    text = ""
    before = ""
    for group in parts:
        text += ("" if not text else "\n" if group[0].after == before else "\n\n") + written(group)
        before = group[-1].key
    return text


def main() -> None:
    plan = read_plan(Path(sys.argv[1]))
    defs = [d for d in definitions(plan.source) if d.key not in plan.gone]
    homes = {name: f.name for f in plan.files for name in f.wanted}
    missing = set(homes) - {d.key for d in defs}
    if missing:
        sys.exit(f"the plan names what is not there: {' '.join(sorted(missing))}")
    for d in defs:
        d.home = homes.get(d.key, plan.rest)
        for name, old, new in plan.edits:
            if name == d.key:
                if d.text.count(old) != 1:
                    sys.exit(f"{name} has not once: {old}")
                d.text = d.text.replace(old, new)
        for dropped in plan.drop:
            d.text = d.text.replace(dropped + "\n", "").strip("\n")
    there = {d.key for d in defs}
    for d in defs:
        d.uses = [n for n in d.uses if n in there]   # (not what a header defines)
    order = {f.name: i for i, f in enumerate(plan.files)}
    at = {d.key: order[d.home] for d in defs}
    wrong = [f"{d.key} ({d.home}) uses {n} ({plan.files[at[n]].name})" for d in defs for n in d.uses if n not in plan.forward and at[n] > order[d.home]]
    if wrong:
        sys.exit("a file would use a later one:\n" + "\n".join(wrong))
    for name in plan.forward:   # (what stands for it is in a header)
        at[name] = next(i for i, f in enumerate(plan.files) if any(re.match(rf"let {name}\b", line) for line in f.header))
    used = {f.name: {plan.files[at[n]].name for d in defs if d.home == f.name for n in d.uses} for f in plan.files}
    for f in plan.files:
        text = laid_out(groups([d for d in defs if d.home == f.name], plan.forward))
        for d in defs:   # (the types and the like that its text names)
            if d.makes and order[d.home] < order[f.name] and re.search(rf"\b({'|'.join(d.makes)})\b", text):
                used[f.name].add(d.home)
        whole = plan.facade and f.name == plan.rest
        opens = "".join(f"{'include' if whole else 'open'} {n[0].upper()}{n[1:]}\n" for n in order if (whole or n in used[f.name]) and n != f.name)
        header = "\n".join(f.header).replace("(* opens *)\n", opens)
        out = plan.source.parent / f"{f.name}.ml"
        out.write_text(f"{header}\n{text}\n", encoding="utf-8")
        print(f"{text.count(chr(10)) + len(f.header):6} lines, {sum(d.home == f.name for d in defs):4} definitions: {out.relative_to(ROOT)}")
    if plan.facade:
        return
    # `Check.name` of what has moved, in the other files: the compiler's, and what is written of it. (Not stdlib/: its comments are in the C++)
    old = plan.source.stem[0].upper() + plan.source.stem[1:]
    def module(home: str) -> str:
        return home[0].upper() + home[1:]

    types = {n: module(d.home) for d in defs for n in d.types}
    moved = {n: module(d.home) for d in defs for n in d.makes} | {d.key: module(d.home) for d in defs if not d.key.startswith("`")} | {n: module(plan.files[at[n]].name) for n in plan.forward}
    writes = [*(ROOT / "compiler" / "ocaml").rglob("*.ml"), *(ROOT / "docs").glob("*.md"), *(ROOT / "tests").glob("*.py")]
    for path in sorted(writes):
        before = text = path.read_text(encoding="utf-8")
        for name in re.findall(rf"(?m)^module (\w+) = (?:\w+\.)*{old}$", text):   # (`module F = Front`, by its own name)
            if name != old and any(moved.get(n, old) != old for n in re.findall(rf"\b{name}\.(\w+)", text)):
                text = re.sub(rf"(?m)^module {name} = {old}\n", "", text)
                text = re.sub(rf"\b{name}\.(?=\w)", f"{old}.", re.sub(rf"(?m)^module {name} = ", f"module {old} = ", text))
        new = re.sub(rf"(: (?:\w+\.)*){old}\.([a-z]\w*)", lambda m: f"{m[1]}{types.get(m[2], old)}.{m[2]}", text)   # (a type)
        new = re.sub(rf"\b{old}\.(\w+)", lambda m: f"{moved.get(m[1], old)}.{m[1]}", new)
        if re.search(rf"(?m)^open {old}$", new):
            words = set(re.findall(r"\w+", text))
            named = {d.home for d in defs if d.key in words or words & set(d.makes)}
            new = re.sub(rf"(?m)^open {old}$", "\n".join(f"open {n[0].upper()}{n[1:]}" for n in order if n in named), new)
        # (`module Check = Semantic.Check`: one such line for each file that is named)
        alias = re.search(rf"(?m)^module {old} = ((?:\w+\.)+){old}$", new)
        if alias:
            others = [module(n) for n in order if re.search(rf"(?<![\w.]){module(n)}\.", new.replace(alias[0], ""))]
            new = new.replace(alias[0], "\n".join(f"module {n} = {alias[1]}{n}" for n in others))
        if new != before:
            path.write_text(new, encoding="utf-8")


if __name__ == "__main__":
    main()
