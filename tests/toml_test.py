# SPDX-License-Identifier: MIT
"""The compiler's reader of TOML (compiler/ocaml/src/syntax/toml.ml) against CPython's tomllib: the same values, in the
same order, and the same files refused; and where an error is said to be.

    python tests/toml_test.py [--random N] [--seed S]

Programs of three kinds: those written here; N random ones (default 4000), half of them damaged; and the files of
CPython's own test_tomllib, where the Python that runs this has its tests.
"""
from __future__ import annotations

import argparse
import datetime
import math
import random
import re
import shutil
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DUMP = ROOT / "_build" / "default" / "compiler" / "ocaml" / "tests" / "toml" / "toml_dump.exe"
SUITE = Path(tomllib.__file__).parent.parent / "test" / "test_tomllib" / "data"

WRITTEN = [
    "", "\n\n", "# only\n", "a = 1", "a = 1\r\nb = 2\r\n", "a.b.c = 1\na.b.d = 2\na.e = 3", '"a b" = 1\n\'c"d\' = 2\n"" = 3', "a . b = 1", '"\\u00e9" = "\\U0001F40D"',
    "[a]\nb = 1\n[a.c]\nd = 2", "[a.b.c]\nx = 1\n[a]\ny = 2\n[a.b]\nz = 3", "[[a]]\nb = 1\n[[a]]\nb = 2\n[a.c]\nd = 3\n[[a.e]]\n[[a.e]]\nf = 4",
    "a = [1, 2, 3,]", "a = [\n  1, # one\n\n  2\n]", "a = [[1], ['x'], []]", "a = {}", "a = { b = 1, c.d = 2, c.e = 3 }", "a = [{ b = 1 }, { b = 2 }]",
    "a = 1_000\nb = 0xDEAD_beef\nc = 0o17\nd = 0b1010\ne = +5\nf = -7\ng = -0\nh = 0", "a = 9223372036854775807\nb = -9223372036854775808",
    "a = 1.5\nb = 1e10\nc = -1.5E-3\nd = 1_0.0_1\ne = 0e0\nf = inf\ng = -inf\nh = +nan\ni = 5e+22", "a = true\nb = false",
    'a = """\nx\ny"""', "a = '''\r\nx\\n\r\ny'''", 'a = """a\\\n   \n   b"""', 'a = """x"""""', "a = ''''x'''''", 'a = "\\b\\t\\n\\f\\r\\"\\\\"', 'a = "tab\there"',
    "a = 1979-05-27\nb = 07:32:00\nc = 07:32:00.123456\nd = 1979-05-27T07:32:00\ne = 1979-05-27 07:32:00Z\nf = 1979-05-27t00:32:00.999999-07:00\ng = 2024-02-29",
    "[a]\nb.c = 1\n[a.b.d]\ne = 2", "[fruit]\napple.color = 1\napple.taste.sweet = true\n[fruit.apple.texture]\nsmooth = true", "[ a . 'b' ]\nc = 1",
    "[a.b.c]\n[a]\nb.d = 1",
    # refused
    "[a.b.c]\n[a]\nb.d = 1\n[a.b]",     "a", "a =", "a = 1 b = 2", "= 1", "a = 1\na = 2", "[a]\n[a]", "[a]\nb = 1\n[a.b]", "a = 1\n[a.b]", "a.b = 1\n[a]", "[a]\nb.c = 1\n[a.b]", "a = {}\n[a.b]", "a = { b = 1 }\na.c = 2",
    "a = [1]\n[[a]]", "[a]\n[[a]]", "[[a]]\n[a]", "[a.b.c]\nz = 9\n[a]\nb.c.t = 1", "a = [1 2]", "a = [1", "a = {b = 1,}", "a = {b = 1\n}", "a = { b.c = 1, b = 2 }", "a = 'x", 'a = "x\n"', 'a = """x',
    'a = "\\x41"', 'a = "\\uD800"', 'a = "\\U00110000"', 'a = "\\u12"', "a = 01", "a = 1__0", "a = _1", "a = 1_", "a = 1.", "a = .5", "a = 1.e5", "a = +0x1", "a = 0x", "a = 1e", "a = True", "a = nope",
    "a = 2023-02-29", "a = 2023-13-01", "a = 24:00:00", "a = 07:32", "a = 1979-05-27T", "a = 1979-05-27 7:32:00", "[a", "[a]b", "[[a]", "[]", "[a.]", "[.a]", "a..b = 1", '"""a""" = 1', "a = 1 # \x01", 'a = "\x01"',
    "a = 1\rb = 2", "a = \x00", "é = 1", "[a] = 1", "a = {b}", "[ [a]]\n", "a = {b = 1, , c = 2}", "a = [,]", "a.b = 1\na = 2", "a = 1\na.b = 2", "[[a.b]]\n[a]\nb.c = 1",
]

# Where the error is, and the start of what is said
PLACES = [
    ("a = 1\na = 2", "2:1: a is given twice: first in line 1"), ("[a]\nb = 1\n\n[a]", "4:2: [a] is given twice: first in line 1"), ("[x]\nk = tiny", "2:5: tiny is no value: a string is in quotes"),
    ("a = [1,\n  2\n  3]", "3:3: expected , or ] in the array, not 3"), ("a = 'x", "1:5: the string has no end on its line"), ("[a\n", "1:3: expected ] after a, not the end of the line"), ("a", "1:2: expected = after a, not the end of the file"),
    ('a = "C:\\dir"', "1:8: a string has no escape \\ and d"),
]


def told(v: object) -> str:
    match v:
        case bool():
            return "true" if v else "false"
        case int():
            return f"i{v}"
        case float():
            return "fnan" if math.isnan(v) else f"f{v:.17g}"
        case str():
            return "s" + v.encode().hex()
        case datetime.datetime() | datetime.date() | datetime.time():
            return "d" + v.isoformat().replace("+00:00", "Z")
        case list():
            return "[" + "".join(told(x) + "," for x in v) + "]"
        case dict():
            return "{" + "".join(f"{told(k)}:{told(x)}," for k, x in v.items()) + "}"
    raise TypeError(type(v))


def expected(data: bytes) -> str:
    try:
        return told(tomllib.loads(data.decode("utf-8")))
    except (tomllib.TOMLDecodeError, UnicodeDecodeError):
        return "error"


def same(got: str, want: str) -> bool:
    if got.startswith("error") or want == "error":
        return got.startswith("error") and want == "error"
    # (an int past 63 bits comes as it is written, b before it, and a fraction of a second with as many digits as it is written with)
    def plain(text: str) -> str:
        text = re.sub(r"b([+-]?\w+)", lambda m: f"i{int(m[1].replace('_', ''), 0)}", text)
        return re.sub(r"(:\d\d)\.(\d+)", lambda m: (m[1] + "." + m[2][:6]).rstrip("0").rstrip("."), text.replace("+00:00", "Z").replace("-00:00", "Z"))
    return got == want or plain(got) == plain(want)


class Maker:
    """Random documents: what a table has is remembered only by chance, so some are wrong by themselves."""

    def __init__(self, rng: random.Random) -> None:
        self.r = rng

    def key(self) -> str:
        k = self.r.choice(["a", "b", "c", "d-e", "f_1", "9"])
        return self.r.choice([k, k, k, f'"{k}"', f"'{k}'", '"x y"'])

    def dotted(self) -> str:
        return ".".join(self.key() for _ in range(self.r.choice([1, 1, 1, 2, 2, 3])))

    def value(self, depth: int = 0) -> str:
        r = self.r
        k = r.randrange(9 if depth < 3 else 6)
        if k == 0:
            return str(r.choice([0, 1, -5, 1234, "1_000", "0x1F", "0o7", "0b11", "+3"]))
        if k == 1:
            return r.choice(["1.5", "-0.0", "1e3", "inf", "nan", "6.02E+23", "0.1"])
        if k == 2:
            return r.choice(["true", "false"])
        if k in (3, 4):
            return r.choice(['"x"', "'y\\z'", '"é\\n"', '""', '"""\nl1\nl2"""', "'''q'q'''", '"""a\\\n  b"""'])
        if k == 5:
            return r.choice(["1979-05-27", "07:32:00", "1979-05-27T07:32:00Z", "1979-05-27 07:32:00-07:00"])
        if k in (6, 7):
            sep = r.choice([", ", ",", ",\n  "])
            return "[" + r.choice(["", "\n", " "]) + sep.join(self.value(depth + 1) for _ in range(r.randrange(4))) + r.choice(["", " ", "\n"]) + "]"
        return "{ " + ", ".join(f"{self.dotted()} = {self.value(depth + 1)}" for _ in range(r.randrange(3))) + " }"

    def document(self) -> str:
        r = self.r
        lines = []
        for _ in range(r.randrange(1, 9)):
            k = r.randrange(10)
            if k < 6:
                lines.append(f"{self.dotted()} = {self.value()}" + r.choice(["", "", " # c"]))
            elif k < 8:
                lines.append(f"[{self.dotted()}]")
            elif k < 9:
                lines.append(f"[[{self.dotted()}]]")
            else:
                lines.append(r.choice(["", "# comment", "  "]))
        return r.choice(["\n", "\n", "\r\n"]).join(lines)

    def damaged(self, text: str) -> str:
        r = self.r
        for _ in range(r.randrange(1, 3)):
            at = r.randrange(len(text) + 1)
            text = r.choice([text[:at] + text[at + 1:], text[:at] + r.choice('[]{}=,."\'\\#\n0_-x ') + text[at:]])
        return text


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--random", type=int, default=4000)
    ap.add_argument("--seed", type=int, default=1)
    args = ap.parse_args()
    make = Maker(random.Random(args.seed))
    texts = [(f"written {i}", t.encode()) for i, t in enumerate(WRITTEN)]
    texts += [("not UTF-8", b"a = '\xff'"), ("a byte order mark", b"\xef\xbb\xbfa = 1")]
    for i in range(args.random):
        t = make.document()
        texts.append((f"random {i}", (make.damaged(t) if i % 2 else t).encode()))
    suite = sorted(SUITE.rglob("*.toml")) if SUITE.is_dir() else []
    texts += [(str(f.relative_to(SUITE)), f.read_bytes()) for f in suite]
    n = len(texts)
    texts += [(f"place {i}", t.encode()) for i, (t, _) in enumerate(PLACES)]
    if shutil.which("dune"):   # (the CI has it built: .github/workflows/ci.yml)
        subprocess.run(["dune", "build", "./compiler/ocaml/tests/toml"], cwd=ROOT, check=True)
    with tempfile.TemporaryDirectory() as tmp:
        files = []
        for i, (_, data) in enumerate(texts):
            files.append(Path(tmp) / f"{i}.toml")
            files[-1].write_bytes(data)
        r = subprocess.run([str(DUMP)], input="\n".join(map(str, files)) + "\n", capture_output=True, text=True, check=True)
    answers = r.stdout.splitlines()
    failed = refused = 0
    if len(answers) != len(texts):
        print(f"FAIL {len(answers)} answers for {len(texts)} files\n{r.stderr}")
        return 1
    for (what, data), got in list(zip(texts, answers))[:n]:
        want = expected(data)
        refused += want == "error"
        if not same(got, want):
            failed += 1
            if failed <= 10:
                print(f"FAIL {what}: {data!r}\n  tomllib: {want}\n  here:    {got}")
    for (text, want), got in zip(PLACES, answers[n:]):
        if not got.startswith("error " + want):
            failed += 1
            print(f"FAIL {text!r}\n  expected: error {want}\n  here:     {got}")
    print(f"{n} files as tomllib reads them, {refused} refused, {len(suite)} of CPython's own; {len(PLACES)} places of errors" if not failed else f"{failed} FAILED of {len(texts)}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
