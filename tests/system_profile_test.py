# SPDX-License-Identifier: MIT
"""The runtime's core stays in mini-C++'s system profile, as far as a compiler and a search can say
(docs/design/mini-cpp.md, section 7), until a reader of the language exists.

    python tests/system_profile_test.py [--cc clang|gcc|emscripten]...

For each unit of the core (runtime/src/core_*.cpp), with each compiler (default: clang and gcc):

- it compiles with -fno-exceptions -fno-rtti -fno-threadsafe-statics, without a warning;
- its undefined symbols are the core's own (snk_...), what it asks of its host (snk_rt_...), and a
  short list of C's (LIBC);
- a program of the units and tests/system/host.c, which is C, links with the C driver, without a C++
  library, and runs.

The words that have no place in the profile (REFUSED) are not in the units, nor in the headers of the
core (runtime/include/snakehead/core/*.hpp), comments and texts left out. What has no word of its own
is found in clang's syntax tree of the same files (refused_nodes; left out where clang is not on
PATH): references, overloads, default arguments, lambdas, member functions, bases, static locals, C-style
casts, pointer arithmetic, a global that is initialised as the program starts. SAMPLES has a line
for each, which the test finds first. snakehead/low.hpp is where casts, pointer arithmetic and built-ins
are, so neither looks into it.
"""
from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
import tempfile
from collections.abc import Iterator
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent
RUNTIME = ROOT / "runtime"
UNITS = sorted((RUNTIME / "src").glob("core_*.cpp"))
HEADERS = sorted((RUNTIME / "include" / "snakehead" / "core").glob("*.hpp"))
HOST = ROOT / "tests" / "system" / "host.c"
OUT = ROOT / "build" / "system_profile"

# the driver for C++ and the one for C, and the symbols' reader
COMPILERS = {"clang": ("clang++", "clang", "nm"), "gcc": ("g++", "gcc", "nm"), "emscripten": ("em++", "emcc", "emnm")}
FLAGS = ["-O2", "-Wall", "-Wextra", "-Werror", "-ffp-contract=off", f"-I{RUNTIME / 'include'}",
         # (a distribution's hardening calls functions of its own)
         "-U_FORTIFY_SOURCE", "-fno-stack-protector"]
CXX_FLAGS = ["-std=c++20", "-fno-exceptions", "-fno-rtti", "-fno-threadsafe-statics"]

# what a unit may take from C. (free, malloc and memchr are not in the note's list: docs/design/c-core.md)
LIBC = {"memcpy", "memmove", "memset", "memcmp", "memchr", "malloc", "free",
        "bcmp",   # what clang makes of a memcmp whose order is not read
        "__stack_pointer"}   # (WebAssembly's, a global of every unit)

REFUSED = [r"\btemplate\b", r"\bnew\b", r"\bdelete\b", r"\breinterpret_cast\b", r"\bconst_cast\b", r"\bdynamic_cast\b", r"\bgoto\b",
           r"\bstd::", r"\btry\b", r"\bcatch\b", r"\bthrow\b", r"\bvirtual\b", r"(?<!enum )\bclass\b", r"\boperator\b", r"\btypeid\b",
           r"\bauto\b", r"\bsetjmp\b", r"\blongjmp\b", r"\b__builtin_\w+", r"\[[&=]?\]\s*[({]", r"\[&", r"\*\w+\+\+", r"\bfallthrough\b"]


def code_of(path: Path) -> list[str]:
    """The file's lines without comments and the contents of texts."""
    text = path.read_text(encoding="utf-8")

    def blank(m: re.Match[str]) -> str:
        s = m.group(0)
        return '""' if s[0] == '"' else "''" if s[0] == "'" else "\n" * s.count("\n")

    return re.sub(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])+\'', blank, text, flags=re.S).split("\n")


def refused_words() -> list[str]:
    return [f"{path.relative_to(ROOT)}:{n}: {m.group(0)!r} is not in the system profile"
            for path in UNITS + HEADERS for n, line in enumerate(code_of(path), 1)
            for word in REFUSED if (m := re.search(word, line))]


Node = dict[str, Any]

# what is refused by the kind of its node alone
KINDS = {"LambdaExpr": "a lambda", "CXXConstructorDecl": "a constructor", "CXXDestructorDecl": "a destructor",
         "CXXMethodDecl": "a member function", "CStyleCastExpr": "a C-style cast", "CXXFunctionalCastExpr": "a function-style cast",
         "CXXForRangeStmt": "a range-based for",
         "FunctionTemplateDecl": "a template", "ClassTemplateDecl": "a template"}
# each found by the test before it reads the core: the finding, and a unit that has it
SAMPLES = [("a reference", "void f(int& x);"), ("a reference", "int g; int& f() { return g; }"),
           ("a reference", "int f(int x) { const int& y = x; return y; }"),
           ("an overload", "int f(int x); int f(long x);"), ("a default argument", "int f(int x = 1);"),
           ("a lambda", "int f(int x) { return [x]() { return x; }(); }"), ("a static local", "int f() { static int n; return ++n; }"),
           ("a constructor", "struct S { S(); };"), ("a destructor", "struct S { ~S(); };"), ("a member function", "struct S { int f(); };"),
           ("a base", "struct A {}; struct S : A {};"), ("a C-style cast", "int f(long x) { return (int)x; }"),
           ("a function-style cast", "int f(long x) { return int(x); }"),
           ("pointer arithmetic", "int* f(int* p) { return p + 1; }"), ("pointer arithmetic", "int* f(int* p) { return ++p; }"),
           ("pointer arithmetic", "int* f(int* p) { p += 2; return p; }"), ("pointer arithmetic", "int f(int* p) { return p[1]; }"),
           ("pointer arithmetic", "long f(int* p, int* q) { return p - q; }"),
           ("an initialiser that runs", "int f(); int g = f();")]


def nodes(tree: Node) -> Iterator[tuple[str, int, Node, Node]]:
    """The tree's nodes that are written in a file, in order: the file, the line, the node and the one
    around it. clang leaves a file or a line out where it is the last one it wrote."""
    file, line = "", 0

    def place(loc: Node) -> None:
        nonlocal file, line
        for part in (loc.get("spellingLoc"), loc.get("expansionLoc")):
            if part:
                place(part)
        file, line = loc.get("file", file), loc.get("line", line)

    def walk(node: Node, around: Node, written: bool) -> Iterator[tuple[str, int, Node, Node]]:
        place(node.get("loc", {}))
        at = (file, line)
        extent = node.get("range", {})
        place(extent.get("begin", {}))
        if "loc" not in node:
            at = (file, line)
        place(extent.get("end", {}))
        written = written and not node.get("isImplicit")   # (a struct's own copy, all of it)
        if written:
            yield (*at, node, around)
        for child in node.get("inner", []):
            if child:
                yield from walk(child, node, written)

    return walk(tree, {}, True)


def type_of(node: Node) -> str:
    t = node.get("type", {})
    return str(t.get("desugaredQualType", t.get("qualType", ""))).removesuffix("const").rstrip()


def is_pointer(node: Node) -> bool:
    return type_of(node).endswith("*")


def finding(node: Node, around: Node, names: dict[str, str]) -> str | None:
    """What of the node has no place in the profile; names: the functions so far, by their names."""
    kind = node.get("kind", "")
    inner = node.get("inner", [])
    if kind in KINDS:
        return KINDS[kind]
    if kind in ("VarDecl", "ParmVarDecl", "FieldDecl") and type_of(node).endswith("&"):
        return "a reference"
    if kind == "ParmVarDecl" and "init" in node:
        return "a default argument"
    if kind == "VarDecl" and node.get("storageClass") == "static" and around.get("kind") == "DeclStmt":
        return "a static local"
    if kind == "CXXRecordDecl" and node.get("bases"):
        return "a base"
    if kind == "FunctionDecl":
        if type_of(node).split("(")[0].rstrip().endswith("&"):
            return "a reference"
        # (the mangled name has the parameters' types; a function with C linkage has one name)
        mangled = str(node.get("mangledName", node["name"]))
        if names.setdefault(f"{around.get('id')} {node['name']}", mangled) != mangled:
            return "an overload"
    if kind in ("BinaryOperator", "CompoundAssignOperator") and node.get("opcode") in ("+", "-", "+=", "-=") and any(map(is_pointer, inner)):
        return "pointer arithmetic"
    if kind == "UnaryOperator" and node.get("opcode") in ("++", "--") and is_pointer(node):
        return "pointer arithmetic"
    if kind == "ArraySubscriptExpr" and all(i.get("castKind") != "ArrayToPointerDecay" for i in inner):
        return "pointer arithmetic"
    return None


def refused_nodes(unit: Path, files: list[Path]) -> list[tuple[str, int, str]] | str:
    """What of files, as unit includes them, has no place in the profile: file, line and what it is; or
    clang's message where it does not read the unit."""
    cmd = ["clang++", *CXX_FLAGS, f"-I{RUNTIME / 'include'}", "-fsyntax-only", str(unit)]
    r = run([*cmd, "-Xclang", "-ast-dump=json"])
    if r.returncode != 0:
        return r.stderr
    wanted = {str(f.resolve()) for f in files}
    names: dict[str, str] = {}
    found = [(file, line, what) for file, line, node, around in nodes(json.loads(r.stdout))
             if file and str(Path(file).resolve()) in wanted and (what := finding(node, around, names))]
    r = run([*cmd, "-Wglobal-constructors"])
    return found + [(m[1], int(m[2]), "an initialiser that runs") for m in re.finditer(r"^(.+?):(\d+):\d+: warning: .*\[-Wglobal-constructors\]", r.stderr, re.M)]


def refused_syntax() -> list[str]:
    fails = []
    with tempfile.TemporaryDirectory() as d:
        for n, (what, text) in enumerate(SAMPLES):
            sample = Path(d) / f"sample{n}.cpp"
            sample.write_text(text + "\n", encoding="utf-8")
            got = refused_nodes(sample, [sample])
            if isinstance(got, str) or what not in [w for _, _, w in got]:
                fails.append(f"the test does not find {what} in: {text} ({got})")
    for unit in UNITS:
        got = refused_nodes(unit, [unit, *HEADERS])
        if isinstance(got, str):
            fails.append(f"clang does not read {unit.name}\n{got}")
        else:
            fails += [f"{Path(file).resolve().relative_to(ROOT)}:{line}: {what} is not in the system profile" for file, line, what in got]
    return sorted(set(fails), key=fails.index)


def run(cmd: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, capture_output=True, text=True, check=False)


def built(cc: str) -> list[str]:
    cxx, c, nm = COMPILERS[cc]
    out = OUT / cc
    out.mkdir(parents=True, exist_ok=True)
    fails: list[str] = []
    objects: list[str] = []
    for unit in UNITS:
        obj = str(out / (unit.stem + ".o"))
        r = run([cxx, *CXX_FLAGS, *FLAGS, "-c", str(unit), "-o", obj])
        if r.returncode != 0:
            fails.append(f"{cc}: {unit.name} does not compile\n{r.stderr}")
            continue
        objects.append(obj)
        r = run([nm, "-u", obj])
        symbols = {line.split()[-1] for line in r.stdout.splitlines() if " U " in f" {line.strip()} "}
        if r.returncode != 0:
            fails.append(f"{cc}: {nm} failed on {unit.name}\n{r.stderr}")
        fails += [f"{cc}: {unit.name} takes {s}, which is neither the core's nor on C's list"
                  for s in sorted(symbols) if not s.startswith("snk_") and s not in LIBC]
    if fails:
        return fails
    host = str(out / "host.o")
    exe = str(out / ("host.js" if cc == "emscripten" else "host"))
    for cmd in ([c, "-std=c11", *FLAGS, "-c", str(HOST), "-o", host], [c, *objects, host, "-o", exe]):
        r = run(cmd)
        if r.returncode != 0:
            return [f"{cc}: {' '.join(cmd[:1])} does not build the core with a host in C\n{r.stderr}"]
    r = run(["node", exe] if cc == "emscripten" else [exe])
    return [] if r.returncode == 0 else [f"{cc}: the core with a host in C: exit status {r.returncode}\n{r.stdout}{r.stderr}"]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", action="append", choices=sorted(COMPILERS))
    args = ap.parse_args()
    if not UNITS or not HEADERS:
        print("FAIL no units of the core found")
        return 1
    fails = refused_words()
    if shutil.which("clang++") is not None:
        fails += refused_syntax()
    else:
        print("skipped the syntax tree: clang++ is not on PATH")
    checked = []
    for cc in args.cc or ["clang", "gcc"]:
        if shutil.which(COMPILERS[cc][0]) is None:
            if args.cc:
                fails.append(f"{cc}: {COMPILERS[cc][0]} is not on PATH")
            else:
                print(f"skipped {cc}: {COMPILERS[cc][0]} is not on PATH")
            continue
        fails += built(cc)
        checked.append(cc)
    for f in fails:
        print("FAIL", f)
    print(f"{len(UNITS)} units and {len(HEADERS)} headers of the core, built with {', '.join(checked) or 'nothing'}: "
          f"{'in the system profile' if not fails else f'{len(fails)} failure(s)'}")
    return 1 if fails or not checked else 0


if __name__ == "__main__":
    sys.exit(main())
