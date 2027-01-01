# SPDX-License-Identifier: MIT
"""snakehead stubgen reads what a host's C++ says by [[clang::annotate("snakehead::...")]].

The JSON dump of clang 17 to 20 leaves the text of an annotation out; dropped, `allocates`,
`noraise` or `reenters` gives a stub that says something else than the C++. A header with each of the
three, written out and through macros, on functions and on methods, is read by each clang found (clang++,
clang++-17 ... clang++-29, or those given) and the stub must say each of them where it is due and nowhere
else. A class that declares snakehead_operators has methods of the shapes its special methods ask for,
or stubgen says which one has not; a std::span parameter is `T | list[T]` or *args. Then clangs whose dumps are changed on the way (a script around the first): one whose JSON
has the text needs no second dump, and one whose plain dump has no annotations stops stubgen.
A module interface is read as plain C++, without modules, which Xcode's clang does not have: what it exports, in each way
there is to write it, is in the stub, and nothing else. With --hosts the stubs of tests/hosts are compared too, as
corpus_test does where it tests clang.

    python tests/stubgen_test.py [--cc clang=PATH ...] [--snakehead PATH] [--hosts]
"""
from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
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
STUB_FILE = 'from snakehead.stubs import function, stubgen\nstubgen(header="api.hpp", namespace="api", output="api.pyi", module="api")\n'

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
struct Equal { static constexpr bool snakehead_operators = true; virtual bool eq(Equal* o) const noexcept; };
struct Fixed { static constexpr bool snakehead_operators = true; bool eq(Fixed* o) const noexcept; };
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
    ("a virtual eq", OWN + "virtual bool eq(Shelf* o) const noexcept; virtual std::int64_t hash() const noexcept; std::int64_t len() noexcept;", ""),
    ("an eq its base has not", " : Base { bool eq(Shelf* o) const noexcept;", "Declare a virtual bool eq(C* other) noexcept (C: the class itself) in Base"),
    ("an eq over a virtual one", " : Equal { std::int64_t len() const noexcept; bool eq(Equal* o) const noexcept override;", ""),
    ("an eq over one that is not virtual", " : Fixed { bool eq(Shelf* o) const noexcept;", "Fixed has eq already"),
    ("the marker = false", " { static constexpr bool snakehead_operators = false; std::int64_t len() noexcept;", "= true;`, or leave it out"),
    ("a base's again", " : Base { std::int64_t len() const noexcept;", "Base has len already"),
]

# a function's parameters, what the stub file says of it, and the stub's line or stubgen's words
PARAMETER_HEADER = """
#pragma once
#include <cstdint>
#include <span>
#include <string_view>
namespace api {
struct Node;
using Texts = std::span<const std::string_view>;
%s
}
"""
PARAMETERS = [
    ("void f(Texts keys, Texts pad = {}) noexcept;", 'args="keys"', "def f(*keys: str, pad: str | list[str] = []) -> None: ..."),
    ("void f(std::int64_t n, std::span<const double> xs, bool b = true) noexcept;", 'keyword_only="b"',
     "def f(n: int, xs: float | list[float], *, b: bool = True) -> None: ..."),
    ("void f(std::span<const std::int32_t> xs) noexcept;", 'args="xs"', "def f(*xs: snakehead.types.i32) -> None: ..."),
    ("void f(std::span<const std::int32_t> xs) noexcept;", "", "a fixed-width number in a union is not supported yet"),
    ("void f(std::span<double> xs) noexcept;", "", "a host does not write what it is given"),
    ("void f(std::span<const double, 3> xs) noexcept;", "", "leave its extent out"),
    ("void f(std::span<Node*> xs) noexcept;", "", "std::span<T* const> of objects"),
    ("Texts f() noexcept;", "", "a std::span is for a parameter"),
    ("bool f(Texts xs) noexcept;", "reenters=True", "a re-entering host call takes no std::span"),
    ("void f(double xs) noexcept;", 'args="xs"', "args=: xs is not a std::span<const T>"),
    ("void f(Texts xs) noexcept;", 'args="ys"', 'args="ys": it has no parameter of that name'),
    ("void f(Texts xs, bool b) noexcept;", 'args="xs", keyword_only="b"', "every parameter after *args is keyword-only already"),
    ("void f(Texts xs, bool) noexcept;", 'args="xs"', "a keyword-only parameter needs a name"),
]


# a class's constructor and init(), what the stub file says of api::Vec, and the decorators of its __init__ in
# the stub, or stubgen's words
CONSTRUCTOR_HEADER = """
#pragma once
namespace api {
struct Vec { %s };
}
"""
BOTH = "Vec(double x = 0.0) noexcept; void init(double x) noexcept;"
CLAIM = '[[clang::annotate("snakehead::noraise")]] '
CONSTRUCTORS: list[tuple[str, str, set[str] | str]] = [
    (BOTH, '"api::Vec::init": function()', set()),
    (BOTH, '"api::Vec::Vec": function(noraise=True)', {"noraise"}),
    (BOTH, '"api::Vec::init": function(noraise=True, allocates=True)', {"allocates", "noraise"}),
    (CLAIM + BOTH, '"api::Vec::init": function()', {"noraise"}),
    (BOTH.replace("void", CLAIM + "void"), '"api::Vec::init": function()', {"noraise"}),
    (BOTH, '"api::Vec::Vec": function(allocates=True)', "say the rest of api::Vec::init"),
    ("Vec() noexcept; double x() noexcept;", '"api::Vec::Vec": function(noraise=True)', "the stub has no __init__ to say this of"),
]

# a module interface: what it exports, and what only looks like an export or an import
INTERFACE = r'''// a host
/* import one;
import two;
*/
module;
#include <cstdint>
#include "near.hpp"
#define TEXT "/* not a comment"
#if 0
#error it isn't here
#endif
export module api;   // export module other;
/* before */ import snakehead;
import <vector>;
import "near.hpp";

const char* const raw = R"x(
import three;
export module four; )" )x";
constexpr int many = 1'000'000; constexpr char quote = '"';
constexpr Near nearer = 3;
int module_level(int module, int import);

namespace api { struct Hidden { int x; }; std::int64_t hidden() noexcept; using Count = snakehead::dict<snakehead::str, snakehead::Int>; }
extern "C++" { extern "C++" { namespace api { std::int64_t linked() noexcept; } } }
export namespace api {
struct Node : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
    [[clang::annotate("snakehead::noraise")]] virtual void step() {}
    std::int64_t near(std::int64_t n) const noexcept;
};
std::int64_t first(Count c) noexcept;
}
export {
namespace api { bool second(double x = 0.5) noexcept; }
}
namespace api {
export [[clang::annotate("snakehead::allocates")]] Node* third() noexcept;
export
std::int64_t fourth() noexcept;
export extern "C" { std::int64_t fifth() noexcept; }
export extern "C" std::int64_t sixth() noexcept;
export template <class T> T no_template(T x) noexcept;
export using Number = double;
}
module :private;
namespace api { std::int64_t own() noexcept { return 1; } }
'''
INTERFACE_STUB_FILE = 'from snakehead.stubs import stubgen\n\nstubgen(module_interface="api.cppm", output="api.pyi", module="api")\n'
INTERFACE_EXPECTED = {"step": {"noraise", "virtual"}, "near": set(), "first": set(), "second": set(), "third": {"allocates"},
                      "fourth": set(), "fifth": set(), "sixth": set()}


def stub(snakehead: Path, clang: str, tmp: Path, header: str = HEADER, functions: str = "") -> tuple[int, str, str]:
    (tmp / "api.hpp").write_text(header)
    (tmp / "api.stubgen.py").write_text(STUB_FILE.replace(')\n', f", attributes=True, functions={{{functions}}})\n") if functions else STUB_FILE)
    out = tmp / "api.pyi"
    out.unlink(missing_ok=True)
    r = subprocess.run([str(snakehead), "stubgen", str(tmp / "api.stubgen.py"), "--cc", f"clang={clang}"],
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
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--hosts", action="store_true", help="the stubs of tests/hosts too, with each clang")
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
            api = tmp / "interface"
            api.mkdir(exist_ok=True)
            (api / "near.hpp").write_text("#pragma once\n#include <cstdint>\nusing Near = std::int64_t;\n")
            (api / "api.stubgen.py").write_text(INTERFACE_STUB_FILE)
            for what, source in (("", INTERFACE), (", CRLF", INTERFACE.replace("\n", "\r\n")), (", a mistake in it", INTERFACE.replace("Number = double", "Number = doubel"))):
                (api / "api.cppm").write_text(source, encoding="utf-8", newline="")
                (api / "api.pyi").unlink(missing_ok=True)
                r = subprocess.run([str(args.snakehead), "stubgen", str(api / "api.stubgen.py"), "--cc", f"clang={clang}"],
                                   capture_output=True, text=True, stdin=subprocess.DEVNULL, cwd=tmp)
                log = r.stdout + r.stderr
                if "mistake" in what:
                    line = source[:source.index("doubel")].count("\n") + 1
                    report(f"{clang}: a module interface{what}", "" if r.returncode and f"api.cppm:{line}:" in log else f"exit {r.returncode}, {log!r}")
                else:
                    got = said((api / "api.pyi").read_text()) if r.returncode == 0 else {}
                    report(f"{clang}: a module interface{what}", "" if got == INTERFACE_EXPECTED else f"{log}{got}, expected {INTERFACE_EXPECTED}")
        if args.hosts:
            projects = [(c, p) for c in clangs for p in sorted((ROOT / "tests" / "hosts").glob("*/snakehead.toml"))]

            def current(pair: tuple[str, Path]) -> str:
                r = subprocess.run([str(args.snakehead), "stubgen", "--check", "--manifest-path", str(pair[1]), "--cc", f"clang={pair[0]}"],
                                   capture_output=True, text=True, stdin=subprocess.DEVNULL, cwd=tmp, check=False)
                return r.stdout + r.stderr if r.returncode else ""
            with ThreadPoolExecutor(min(4, os.cpu_count() or 1)) as pool:
                for (clang, project), log in zip(projects, pool.map(current, projects)):
                    report(f"{clang}: the stubs of {project.parent.name}", log)
        for (what, methods, why) in SHAPES:
            header = SHAPE_HEADER % methods
            code, log, text = stub(args.snakehead, clangs[0], tmp, header)
            report(f"operators: {what}", "" if (why in log if code else why == "" and "__len__" in text)
                   else f"exit {code}, {log!r}, expected {why!r}")
        for declared, says, expected in PARAMETERS:
            code, log, text = stub(args.snakehead, clangs[0], tmp, PARAMETER_HEADER % declared, f'"api::f": function({says})')
            report(f"parameters: {declared} {says}", "" if expected in log + text else f"exit {code}, {log!r}, {text!r}, expected {expected!r}")
        for declared, says, expected in CONSTRUCTORS:
            code, log, text = stub(args.snakehead, clangs[0], tmp, CONSTRUCTOR_HEADER % declared, says)
            good = code != 0 and expected in log if isinstance(expected, str) else said(text).get("__init__") == expected
            report(f"constructors: {declared} {says}", "" if good else f"exit {code}, {log!r}, {text!r}, expected {expected!r}")
        # the same file run by CPython writes the same stub
        code, log, want = stub(args.snakehead, clangs[0], tmp)
        env = {**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat"), "SNAKEHEAD": str(args.snakehead), "PYTHONDONTWRITEBYTECODE": "1"}
        (tmp / "api.pyi").unlink()
        python = [sys.executable, "api.stubgen.py", "--check"], [sys.executable, "api.stubgen.py"]
        ends = []
        for command in python:
            r = subprocess.run(command, capture_output=True, text=True, stdin=subprocess.DEVNULL, cwd=tmp, env=env)
            ends.append((r.returncode, (tmp / "api.pyi").read_text() if (tmp / "api.pyi").exists() else None))
        report("python api.stubgen.py", "" if code == 0 and ends == [(1, None), (0, want)] else f"{ends}, {log!r}")
        for what, text, why in (("no import", 'stubgen(header="api.hpp", output="api.pyi", module="api")\n', "not_read.stubgen.py:1:1: error: stubgen is not imported"),
                                ("function without its import", 'from snakehead.stubs import stubgen\nstubgen(functions={"f": function()})\n', ":2:25: error: function is not imported"),
                                ("code", "import os\n", "is read, not run"),
                                ("two calls", "from snakehead.stubs import stubgen\n" + 'stubgen(header="a", output="b", module="c")\n' * 2, "has one call stubgen(...)")):
            (tmp / "not_read.stubgen.py").write_text(text, encoding="utf-8")
            r = subprocess.run([str(args.snakehead), "stubgen", "not_read.stubgen.py"], capture_output=True, text=True, cwd=tmp)
            report(f"refused: {what}", "" if r.returncode == 1 and why in r.stderr else r.stderr)
        # a stub and a program of 0.2, whose names all came from the package itself
        old = tmp / "old"
        shutil.copytree(ROOT / "tests" / "hosts" / "counter", old, ignore=shutil.ignore_patterns("build", "__pycache__"))
        for f in [*old.glob("*.py"), *old.glob("*.pyi")]:
            text = re.sub(r"^import snakehead\.types$", "import snakehead", f.read_text(encoding="utf-8"), flags=re.M)
            text = re.sub(r"from snakehead\.(pragma|types|runtime) import", "from snakehead import", text)
            f.write_text(text.replace("snakehead.types.", "snakehead."), encoding="utf-8")
        for name in ("report.py", "tally.py"):
            r = subprocess.run([str(args.snakehead), "check", str(old / name)], capture_output=True, text=True, check=False)
            report(f"the names of 0.2: {name}", r.stderr if r.returncode else "")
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
