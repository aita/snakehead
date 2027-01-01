# SPDX-License-Identifier: MIT
"""Runs one program under CPython, the compiled C++ and the VM, and says how they differ.

A program is the text gen.py writes. The compiler may reject any of it: the top-level definition
an error names is left out, with what uses it, and the rest is tried again (`accepted`), so one
rejected statement does not cost the other units of its program.
"""
from __future__ import annotations

import ast
import os
import re
import resource
import subprocess
import sys
from collections import Counter
from collections.abc import Callable, Iterator
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
# (SNAKEHEAD_FUZZ_ROOT: a copy of the tree, built, so that a long run is not disturbed by a rebuild of this one)
SNAKEHEAD = Path(os.environ.get("SNAKEHEAD_FUZZ_ROOT", ROOT)) / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
MEMORY = 3 << 30
OUTPUT = 4 << 20
ENV = dict(os.environ, PYTHONPATH=str(ROOT / "cpython-compat"), PYTHONHASHSEED="0", SNAKEHEAD_HASH_SEED="0", PYTHONDONTWRITEBYTECODE="1", PYTHONWARNINGS="ignore")
# what CPython itself ran out of, or what SPEC.md 8.1 lets differ
UNFAIR = re.compile(r"MemoryError|RecursionError|not iterable: coroutine")
# what the runtime refuses by decision, or what is being fixed elsewhere
KNOWN = re.compile(r"a range\(\) whose values pass 64 bits"          # docs/design/integers.md, a raw counter
                   r"|expected (dict|list|tuple)\b.*, got (dict|list|tuple)\b")
TARGETS = ["vm", "dev", "release"]


@dataclass
class Ran:
    out: str
    err: str
    code: int | str

    def outcome(self) -> str:
        """The exit status, and the exception and the frames of an uncaught one's report."""
        if self.code != 1:
            return f"exit {self.code}"
        # (not the library's own: which of them a traceback shows is SPEC.md 8.1 item 3)
        # (nor those of an exception a generator's close() dropped, reported and ignored)
        err = re.sub(r"^Exception ignored .*\n(Traceback .*\n(?: .*\n)*\S.*\n)?", "", self.err, flags=re.M)
        frames = re.findall(r'^  File "[^"]*\bp\.py", line (\d+), in (\S+)', err, re.M)
        # (known: a generator expression any() or all() takes is a loop here, with no frame of its own)
        frames = [f for f in frames if f[1] != "<genexpr>"]
        lines = [x for x in self.err.splitlines() if x.strip()]
        return f"exit 1: {lines[-1] if lines else ''} at {' '.join(f'{f}:{n}' for n, f in frames)}"


@dataclass
class Fault:
    target: str
    kind: str        # diff, crash, hang, compile, internal
    text: str
    unit: str = ""

    def signature(self) -> str:
        """The same for two programs that show the same fault, as far as the text tells."""
        if self.kind == "diff":
            return f"{self.target} diff"
        text = re.sub(r"\d+", "N", self.text.splitlines()[0] if self.text else "")
        return f"{self.target} {self.kind}: {re.sub(r'(?<=[a-zA-Z_])N(_?N)*', '', text)[:220]}"


@dataclass
class Result:
    faults: list[Fault] = field(default_factory=list)
    rejected: Counter[str] = field(default_factory=Counter)
    source: str = ""
    vm_source: str = ""      # what of it the VM takes, where that is less
    units: int = 0
    note: str = ""


def limits() -> None:
    resource.setrlimit(resource.RLIMIT_AS, (MEMORY, MEMORY))
    resource.setrlimit(resource.RLIMIT_FSIZE, (OUTPUT, OUTPUT))
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))


def run(cmd: list[str], folder: Path, timeout: float, limited: bool = True) -> Ran:
    out, err = folder / "stdout.txt", folder / "stderr.txt"
    with out.open("wb") as o, err.open("wb") as e:
        try:
            code: int | str = subprocess.run(cmd, stdout=o, stderr=e, stdin=subprocess.DEVNULL, cwd=folder, env=ENV, timeout=timeout,
                                             preexec_fn=limits if limited else None).returncode
        except subprocess.TimeoutExpired:
            code = "timeout"
    return Ran(out.read_text("utf-8", "replace"), err.read_text("utf-8", "replace"), code)


# -- leaving out what is rejected ---------------------------------------------------------------


def names_of(node: ast.AST) -> set[str]:
    found = {n.id for n in ast.walk(node) if isinstance(n, ast.Name)}
    for n in ast.walk(node):
        if isinstance(n, ast.Attribute):
            found.add("." + n.attr)
    return found


def without(source: str, line: int) -> str | None:
    """The program without the top-level definition at [line] and what uses it."""
    tree = ast.parse(source)
    out: set[int] = set()
    gone: set[str] = set()
    for i, s in enumerate(tree.body):
        first = min([s.lineno] + [d.lineno for d in getattr(s, "decorator_list", [])])
        if first <= line <= (s.end_lineno or first):
            if isinstance(s, ast.FunctionDef | ast.ClassDef) and s.name not in ("tr", "run", "Guard", "Box", "Oops", "SubOops"):
                gone.add(s.name)
            elif not isinstance(s, ast.Expr):
                return None
            out.add(i)
    if not out:
        return None
    again = True
    while again:
        again = False
        for i, s in enumerate(tree.body):
            if i not in out and names_of(s) & gone:
                out.add(i)
                again = True
                if isinstance(s, ast.FunctionDef | ast.ClassDef):
                    gone.add(s.name)
    lines = source.splitlines()
    for i in out:
        s = tree.body[i]
        first = min([s.lineno] + [d.lineno for d in getattr(s, "decorator_list", [])])
        for k in range(first - 1, s.end_lineno or first):
            lines[k] = ""
    return "\n".join(lines) + "\n"


ERROR = re.compile(r"^\S*?p\.py:(\d+):(\d+): error: (.*)$", re.M)
FLAGS = ['--config=lints.cpython-diff="error"', '--config=lints.cpython-may-diff="off"', '--config=lints.always-raises="off"']


def accepted(source: str, folder: Path, command: list[str], result: Result, target: str) -> str | None:
    """What of the program the command compiles."""
    for _ in range(60):
        (folder / "p.py").write_text(source)
        r = run([str(SNAKEHEAD), *command, *FLAGS], folder, 60, limited=False)
        if r.code == 0:
            return source
        found = ERROR.search(r.err)
        if r.code == "timeout" or found is None or "internal error" in r.err or "Fatal error" in r.err:
            first = next((x for x in r.err.splitlines() if "internal error" in x or "exception" in x or "error" in x), r.err[:300])
            result.faults.append(Fault(target, "internal", f"{r.code}: {first}\n{r.err[:2000]}"))
            return None
        result.rejected[f"{target}: " + re.sub(r"\d+", "N", found[3])[:150]] += 1
        less = without(source, int(found[1]))
        if less is None:
            result.note = "rejected: " + found[0]
            return None
        source = less
    return None


# -- comparing ----------------------------------------------------------------------------------


def sections(out: str) -> dict[str, str]:
    """The output of each unit, by the line `run` ends it with."""
    found: dict[str, str] = {}
    part: list[str] = []
    for line in out.split("\n"):
        part.append(line)
        m = re.fullmatch(r"(\d+) \[[\d, ]*\]", line)
        if m:
            found[m[1]] = "\n".join(part)
            part = []
    found["end"] = "\n".join(part)
    return found


def first_difference(want: str, got: str) -> str:
    for i, (a, b) in enumerate(zip(want.split("\n") + ["<end>"], got.split("\n") + ["<end>"])):
        if a != b:
            return f"line {i + 1}\n  CPython: {a[:400]}\n  got:     {b[:400]}"
    return "?"


def compare(want: Ran, got: Ran, target: str) -> list[Fault]:
    found = []
    if got.code == "timeout":
        return [Fault(target, "hang", "no end")]
    if isinstance(got.code, int) and (got.code < 0 or got.code > 1):
        err = [x for x in got.err.splitlines() if x.strip()]
        found.append(Fault(target, "crash", f"exit {got.code}: {err[0] if err else ''}\n" + got.err[-3000:]))
    w, g = sections(want.out), sections(got.out)
    if KNOWN.search(got.err):
        return []
    for n, text in w.items():
        if n not in g:
            if not found:
                found.append(Fault(target, "diff", f"unit {n} did not end: {got.outcome()}", n))
            break
        if g[n] != text and not (n == "end" and found) and not KNOWN.search(g[n]):
            found.append(Fault(target, "diff", first_difference(text, g[n]), n))
    if not found and want.outcome() != got.outcome():
        found.append(Fault(target, "diff", f"CPython: {want.outcome()}\n  got:     {got.outcome()}", "end"))
    return found


def cpython(source: str, folder: Path) -> tuple[str, Ran] | None:
    """CPython's run, without the units it does not end in time or runs out of memory in."""
    for _ in range(6):
        (folder / "p.py").write_text(source)
        r = run([sys.executable, "p.py"], folder, 5)
        text = r.out + r.err
        if r.code in (0, 1) and not UNFAIR.search(text) and (folder / "stdout.txt").stat().st_size < OUTPUT // 2:
            return source, r
        done = re.findall(r"^(\d+) \[[\d, ]*\]$", r.out, re.M)
        if UNFAIR.search(r.out):
            bad = next((n for n, s in sections(r.out).items() if UNFAIR.search(s)), "")
        else:
            bad = str(next((n for n in units_of(source) if str(n) not in done), ""))
        at = re.search(rf"^def u{bad}\(", source, re.M) if bad.isdigit() else None
        if at is None:
            at = re.search(r"^u\d+\(\)$", source, re.M)
        less = without(source, source.count("\n", 0, at.start()) + 1) if at else None
        if less is None:
            return None
        source = less
    return None


def units_of(source: str) -> list[int]:
    return [int(n) for n in re.findall(r"^run\((\d+), u\d+\)$", source, re.M)]


def python_line(folder: Path, name: str, line: int) -> int | None:
    """The Python line of a C++ line, by the source map."""
    best = None
    maps = list(folder.glob("build/*/p.snkmap"))
    if not maps or not name.endswith("p.cpp") and not name.endswith("p.hpp"):
        return None
    text = Path(name).read_text().splitlines() if Path(name).is_file() else []
    for i in range(min(line, len(text)) - 1, -1, -1):
        m = re.search(r"// L(\d+):", text[i])
        if m:
            best = int(m[1])
            break
    return best


def runner(target: str, folder: Path, result: Result, shvm: str) -> Callable[[str], Ran | None]:
    """Compiles for the target and runs."""
    def go(source: str) -> Ran | None:
        (folder / "p.py").write_text(source)
        if target == "vm":
            c = run([str(SNAKEHEAD), "build", "--vm", "p.py", "-o", "p.shbc", *FLAGS], folder, 60, limited=False)
            if c.code != 0:
                return None
            return run([shvm, "p.shbc"], folder, 60)
        c = run([str(SNAKEHEAD), "build", "p.py", *(["--release"] if target == "release" else []), *FLAGS], folder, 400, limited=False)
        if c.code != 0:
            found = re.search(r"^(\S+?):(\d+):\d+: (?:fatal )?error: (.*)$", c.err + "\n" + c.out, re.M)
            text = found[3] if found else (c.err[-600:] or str(c.code))
            line = python_line(folder, str(folder / found[1]) if found else "", int(found[2])) if found else None
            at = (c.err + c.out).find(found[0]) if found else 0
            result.faults.append(Fault(target, "compile", text + "\n" + (c.err + c.out)[at:at + 1500], f"line {line}"))
            return None
        exe = next(folder.glob(f"build/*{'release' if target == 'release' else 'dev'}/p.exe"))
        return run([str(exe)], folder, 60)
    return go


def examine(source: str, folder: Path, targets: list[str], shvm: str) -> Result:
    result = Result(source=source)
    folder.mkdir(parents=True, exist_ok=True)
    kept = accepted(source, folder, ["emit", "cpp", "p.py", "-o", "cpp"], result, "check")
    if kept is None:
        return result
    ran = cpython(kept, folder)
    if ran is None:
        result.note = result.note or "CPython does not end it"
        return result
    source, want = ran
    result.source = source
    result.units = len(units_of(source))
    for target in targets:
        text, expected = source, want
        if target == "vm":
            less = accepted(source, folder, ["build", "--vm", "p.py", "-o", "p.shbc"], result, "vm")
            if less is None:
                continue
            if less != source:
                text, again = less, cpython(less, folder)
                if again is None:
                    continue
                text, expected = again
                result.vm_source = text
        for _ in range(8):
            seen = len(result.faults)
            got = runner(target, folder, result, shvm)(text)
            if got is not None:
                result.faults += compare(expected, got, target)
                break
            if len(result.faults) == seen or not result.faults[-1].unit[5:].isdigit():
                break
            # (a definition whose C++ does not compile is left out, and the rest tried)
            smaller = without(text, int(result.faults[-1].unit[5:]))
            again = cpython(smaller, folder) if smaller else None
            if again is None:
                break
            text, expected = again
    return result


def seeds(text: str) -> Iterator[int]:
    a, _, b = text.partition(":")
    yield from range(int(a), int(b) if b else int(a) + 1)
