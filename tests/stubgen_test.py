# SPDX-License-Identifier: MIT
"""snakehead stubgen reads what a host's C++ says by [[clang::annotate("snakehead::...")]].

The JSON dump of clang 17 to 20 leaves the text of an annotation out; dropped, `allocates`,
`noraise` or `reenters` gives a stub that says something else than the C++. A header with each of the
three, written out and through macros, on functions and on methods, is read by each clang found (clang++,
clang++-17 ... clang++-29, or those given) and the stub must say each of them where it is due and nowhere
else. A class that declares snakehead_operators has methods of the shapes its special methods ask for,
or stubgen says which one has not. Then clangs whose dumps are changed on the way (a script around the first): one whose JSON
has the text needs no second dump, and one whose plain dump has no annotations stops stubgen.

    python tests/stubgen_test.py [--cc clang=PATH ...] [--snakehead PATH]
"""
from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

HEADER = r"""
#pragma once
#include <cstdint>
#include <string_view>
#define ALLOCATES [[clang::annotate("snakehead::allocates")]]
#define SAYS(what) [[clang::annotate("snakehead::" #what)]]
#define NORAISE_TEXT "snakehead::noraise"
namespace api {
template <class T> struct Box { [[clang::annotate("other")]] T* get() noexcept; };
struct Node {
    Node* plain() noexcept;
    [[clang::annotate("two\nlines \"snakehead\"", 3)]] Node* other() noexcept;
    [[clang::annotate("snakehead::allocates")]] Node* direct() noexcept;
    ALLOCATES Node* macro() noexcept;
    __attribute__((annotate("snakehead::allocates"))) Node* gnu() noexcept;
    virtual void step();
    [[clang::annotate("snakehead::noraise")]] virtual void quiet();
    SAYS(noraise) virtual void quiet_macro();
    [[clang::annotate(NORAISE_TEXT)]] virtual void quiet_text();
};
inline Box<int> box;
std::int64_t count() noexcept;
[[clang::annotate("snakehead::allocates")]] Node* make() noexcept;
SAYS(allocates) Node* make_macro() noexcept;
[[clang::annotate("snakehead::reenters")]] bool run() noexcept;
SAYS(reenters) bool run_macro(std::int64_t n) noexcept;
}
"""
SNKSTUB = 'stubgen(header="api.hpp", namespace="api", output="api.pyi", module="api")\n'

EXPECTED = {
    "plain": set(), "other": set(), "direct": {"allocates"}, "macro": {"allocates"}, "gnu": {"allocates"},
    "step": {"virtual"}, "quiet": {"virtual", "noraise"}, "quiet_macro": {"virtual", "noraise"},
    "quiet_text": {"virtual", "noraise"},
    "count": set(), "make": {"allocates"}, "make_macro": {"allocates"}, "run": {"reenters"}, "run_macro": {"reenters"},
}

# a clang around the real one: "json" writes a text into each annotation of the JSON dump and
# refuses a plain dump, "mute" takes the annotations out of the plain dump
WRAPPER = """#!{python}
import re, subprocess, sys
args = sys.argv[1:]
mode = {mode!r}
if mode == "json" and "-ast-dump" in args:
    sys.exit("a second dump was asked for")
r = subprocess.run([{clang!r}, *args], stdout=subprocess.PIPE, text=True)
out = r.stdout
if mode == "json" and "-ast-dump=json" in args:
    out = out.replace('"kind": "AnnotateAttr"', '"kind": "AnnotateAttr", "annotation": "snakehead::allocates"')
if mode == "mute" and "-ast-dump" in args:
    out = out.replace("-AnnotateAttr ", "-SomeAttr ")
sys.stdout.write(out)
sys.exit(r.returncode)
"""


# a class with snakehead_operators and these methods: what stubgen says of it ("" for nothing)
SHAPE_HEADER = """
#pragma once
#include <cstdint>
namespace api {
struct Base { static constexpr bool snakehead_operators = true; std::int64_t len() const noexcept; };
struct Shelf%s
};
}
"""
OWN = " { static constexpr bool snakehead_operators = true; "
SHAPES = [
    ("a container", OWN + "std::int64_t len() const noexcept; double at(std::int64_t i) const noexcept;", ""),
    ("the marker inherited", " : Base { double at(std::int64_t i) noexcept;", ""),
    ("a len that is no length", OWN + "double len() const noexcept;", "`std::int64_t len() noexcept`"),
    ("a virtual len", OWN + "virtual std::int64_t len() const noexcept;", "not virtual and not static"),
    ("a len that may throw", OWN + "std::int64_t len() const;", "`std::int64_t len() noexcept`"),
    ("an at of a name", OWN + "std::int64_t len() noexcept; int at(double x) noexcept;", "`T at(std::int64_t i) noexcept`"),
    ("an at alone", OWN + "double at(std::int64_t i) noexcept;", "__getitem__ needs a len()"),
    ("two of them", OWN + "std::int64_t len() noexcept; double at(std::int64_t i) noexcept; double at(std::int64_t i) const noexcept;",
     "at is overloaded"),
    ("operators", OWN + "Shelf* add(double k) const noexcept; Shelf* rmul(double k) noexcept; Shelf* neg() noexcept; bool eq(const Shelf* o) const noexcept; "
     "std::int64_t hash() const noexcept; std::int64_t len() noexcept;", ""),
    ("an eq of another class", OWN + "bool eq(Base* o) noexcept;", "`bool eq(C* other) noexcept (C: the class itself)`"),
    ("an eq that may throw", OWN + "bool eq(Shelf* o);", "`bool eq(C* other) noexcept"),
    ("a hash alone", OWN + "std::int64_t hash() noexcept;", "__hash__ needs an eq()"),
    ("an add of nothing", OWN + "void add(Shelf* o) noexcept;", "`R add(T other) noexcept`"),
    ("a virtual add", OWN + "virtual Shelf* add(Shelf* o) noexcept;", "not virtual and not static"),
    ("two of mul", OWN + "Shelf* mul(double k) noexcept; Shelf* mul(Shelf* o) noexcept;", "mul is overloaded"),
    ("an in-place add", OWN + "Shelf* iadd(Shelf* o) noexcept;", "`a += b` is `a = a + b`, by add()"),
    ("a base's again", " : Base { std::int64_t len() const noexcept;", "Base has a len already"),
]


def stub(snakehead: Path, clang: str, tmp: Path, header: str = HEADER) -> tuple[int, str, str]:
    (tmp / "api.hpp").write_text(header)
    (tmp / "api.snkstub").write_text(SNKSTUB)
    out = tmp / "api.pyi"
    out.unlink(missing_ok=True)
    r = subprocess.run([str(snakehead), "stubgen", str(tmp / "api.snkstub"), "--cc", f"clang={clang}"],
                       capture_output=True, text=True, stdin=subprocess.DEVNULL, cwd=tmp)
    return r.returncode, r.stdout + r.stderr, out.read_text() if out.exists() else ""


def said(text: str) -> dict[str, set[str]]:
    """The decorators of each function and method of a stub, but @cpp."""
    found: dict[str, set[str]] = {}
    marks: set[str] = set()
    for line in text.splitlines():
        if m := re.match(r"\s*@(\w+)", line):
            marks.add(m[1])
        elif m := re.match(r"\s*def (\w+)", line):
            found[m[1]] = marks - {"cpp"}
            marks = set()
        elif line.strip():
            marks = set()
    return found


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--cc", action="append", help="clang=PATH (default: every clang++ found)")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "bin" / "main.exe")
    args = ap.parse_args()
    clangs = [c.removeprefix("clang=") for c in args.cc] if args.cc else \
        [p for n in ("clang++", *(f"clang++-{v}" for v in range(17, 30))) if (p := shutil.which(n))]
    if not clangs:
        sys.exit("no clang++ found")
    fails = 0

    def report(name: str, why: str) -> None:
        nonlocal fails
        fails += why != ""
        print(f"FAIL {name}: {why}" if why else f"ok   {name}")

    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        for clang in clangs:
            code, log, text = stub(args.snakehead, clang, tmp)
            got = said(text)
            wrong = [f"{n}: {sorted(got.get(n, {'(not in the stub)'}))}, expected {sorted(e)}"
                     for n, e in EXPECTED.items() if got.get(n) != e]
            report(clang, log if code else "; ".join(wrong))
        for (what, methods, why) in SHAPES:
            header = SHAPE_HEADER % methods
            code, log, text = stub(args.snakehead, clangs[0], tmp, header)
            report(f"operators: {what}", "" if (why in log if code else why == "" and "__len__" in text)
                   else f"exit {code}, {log!r}, expected {why!r}")
        if os.name == "posix":
            for mode in ("json", "mute"):
                fake = tmp / f"clang-{mode}"
                fake.write_text(WRAPPER.format(python=sys.executable, mode=mode, clang=clangs[0]))
                fake.chmod(0o755)
                code, log, text = stub(args.snakehead, str(fake), tmp)
                if mode == "json":
                    report("a JSON dump with the text", log if code else
                           "" if said(text).get("other") == {"allocates"} else "the dump's own text was not taken")
                else:
                    report("no text in either dump", "" if code and "cannot read the text" in log and not text
                           else f"exit {code}, {log!r}")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
