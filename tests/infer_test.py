# SPDX-License-Identifier: MIT
"""Type inference (COMPILER.md, "Inference"): the programs of tests/infer, written without hints.

For each program P:

- `snakehead check --show-inferred P` prints the hints inference filled, compared with
  tests/infer/expected/P.txt (`--update` rewrites them);
- the source with those hints written in (`snakehead check --emit-annotated P`, a stand-in for
  `snakehead fmt`) passes `mypy --strict`;
- `snakehead cpp P` and `snakehead cpp annotated(P)` write the same C++, comments aside (the checker
  sees the same program either way: the slots written are exactly the slots filled).

Then the record of written hints (D6): a recorded hint unchanged in the source is inferred
again, an edited one is fixed; an unannotated function never called (D7) is a warning, and
not compiled; and a program without hints against a host API (tests/hosts/attrs): a host
property with a setter assigned in an `__init__` is no field to infer, and a parameter whose
property is set takes the host class. (corpus_test.py runs the programs against CPython.)

    python tests/infer_test.py [--snakehead PATH] [--update]
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CASES = ROOT / "tests" / "infer"
EXPECTED = CASES / "expected"


def run(cmd: list[str], cwd: Path | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, capture_output=True, text=True, cwd=cwd)


def code_lines(d: Path) -> list[str]:
    """The C++ files Snakehead wrote, comment lines and blank lines left out (they quote the source)."""
    out = []
    for f in sorted(d.iterdir()):
        if f.suffix in (".cppm", ".cpp", ".hpp"):
            out.append(f"== {f.name}")
            for ln in f.read_text(encoding="utf-8").splitlines():
                s = ln.strip()
                if s and not s.startswith("//"):
                    # names made from a place (snk_h_comp_52_11) are locations, which may move
                    line = re.sub(r"_\d+_\d+\b", "_L_C", re.sub(r"\s*//.*$", "", ln))
                    # the Python line numbers move when a hint line (or the future import)
                    # is inserted; the lowering comparison ignores them (golden/corpus check them)
                    line = re.sub(r'(\bFunction fn_\{"[^"]*", "[^"]*", )\d+', r"\1L", line)
                    line = re.sub(r"\b(SNK_(?:SAFEPOINT|CHECK))\(\d+\)", r"\1(L)", line)
                    line = re.sub(r"\b(SNK_REQUIRE\(.*, )\d+\);", r"\1L);", line)
                    # location arguments of the runtime's helpers: a Python line
                    for marker in ("snakehead::tb_here(", "snakehead::run_main("):
                        if marker in line:
                            at = line.rfind(", ")
                            close = line.find(")", at + 2)
                            if at >= 0 and close > 0 and line[at + 2:close].isdigit():
                                line = line[:at] + ", L" + line[close:]
                    out.append(line)
    return out


def mypy(file: Path) -> tuple[bool, str]:
    env = dict(os.environ)
    env["MYPYPATH"] = str(ROOT / "cpython-compat")
    r = subprocess.run([sys.executable, "-m", "mypy", "--config-file", str(ROOT / "mypy.ini"), "--strict", "--no-incremental", file.name],
                       cwd=file.parent, env=env, capture_output=True, text=True)
    return r.returncode == 0, r.stdout.strip()


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--update", action="store_true")
    args = ap.parse_args()
    snakehead = str(args.snakehead)
    failed = 0
    programs = sorted(CASES.glob("*.py"))
    for p in programs:
        rel = p.relative_to(ROOT).as_posix()
        r = run([snakehead, "check", "--no-ast-compare", "--show-inferred", rel], cwd=ROOT)
        if r.returncode != 0:
            print(f"FAIL {p.name}: check failed\n{r.stderr}")
            failed += 1
            continue
        shown = "".join(ln + "\n" for ln in r.stdout.splitlines() if not ln.endswith(": ok"))
        exp = EXPECTED / (p.stem + ".txt")
        if args.update:
            EXPECTED.mkdir(exist_ok=True)
            exp.write_bytes(shown.encode("utf-8"))
        elif not exp.exists() or exp.read_bytes().replace(b"\r", b"").decode("utf-8") != shown:
            print(f"FAIL {p.name}: --show-inferred differs from {exp.relative_to(ROOT).as_posix()}\n{shown}")
            failed += 1
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            ann = run([snakehead, "check", "--no-ast-compare", "--emit-annotated", rel], cwd=ROOT)
            if ann.returncode != 0:
                print(f"FAIL {p.name}: --emit-annotated failed\n{ann.stderr}")
                failed += 1
                continue
            (t / "annotated").mkdir()
            annotated = t / "annotated" / p.name
            annotated.write_bytes(ann.stdout.encode("utf-8"))
            ok, out = mypy(annotated)
            if not ok:
                print(f"FAIL {p.name}: mypy --strict on the annotated source\n    " + out.replace("\n", "\n    "))
                failed += 1
            # build(P) == build(annotated(P)): the same C++, comments aside
            (t / "a").mkdir()
            (t / "b").mkdir()
            ra = run([snakehead, "cpp", str(p), "-o", str(t / "a")])
            rb = run([snakehead, "cpp", str(annotated), "-o", str(t / "b")])
            if ra.returncode != 0 or rb.returncode != 0:
                print(f"FAIL {p.name}: snakehead cpp failed\n{ra.stderr}{rb.stderr}")
                failed += 1
            elif code_lines(t / "a") != code_lines(t / "b"):
                a, b = code_lines(t / "a"), code_lines(t / "b")
                diff = next((i for i in range(min(len(a), len(b))) if a[i] != b[i]), min(len(a), len(b)))
                print(f"FAIL {p.name}: the C++ of P and of annotated(P) differ at line {diff}:\n  {a[diff:diff+3]}\n  {b[diff:diff+3]}")
                failed += 1
    failed += record_test(snakehead)
    failed += uncalled_test(snakehead)
    failed += host_test(snakehead)
    total = len(programs) + 3
    print(f"{total - failed} of {total} inference tests as expected" if failed <= total else f"{failed} failures")
    return 1 if failed else 0


DOUBLE = '''def double(x):
    return x * 2


def main():
    print(double(2))


if __name__ == "__main__":
    main()
'''


def record_test(snakehead: str) -> int:
    """D6: hints in the record and unchanged in the source are inferred again; edited ones are fixed."""
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        src = t / "src" / "double.py"
        src.parent.mkdir()
        src.write_text(DOUBLE, encoding="utf-8")
        rec = t / "hints.txt"
        r = run([snakehead, "check", "--no-ast-compare", "--emit-annotated", "--write-record", str(rec), "double.py"], cwd=src.parent)
        if r.returncode != 0:
            print(f"FAIL record: --emit-annotated failed\n{r.stderr}")
            return 1
        ann = t / "double.py"
        # a caller now passes a float: recorded hints follow it, as if never written
        ann.write_text(r.stdout.replace("double(2))", "double(2.5))"), encoding="utf-8")
        with_rec = run([snakehead, "check", "--no-ast-compare", "--record", str(rec), "--show-inferred", "double.py"], cwd=t)
        without = run([snakehead, "check", "--no-ast-compare", "double.py"], cwd=t)
        if with_rec.returncode != 0 or "def double(x: float) -> float" not in with_rec.stdout:
            print(f"FAIL record: a recorded hint was not inferred again\n{with_rec.stdout}{with_rec.stderr}")
            return 1
        if without.returncode == 0:
            print("FAIL record: without the record, the written hints should be fixed (and rejected)")
            return 1
        # the user edits one hint: it is fixed, the recorded others still follow
        ann.write_text(ann.read_text(encoding="utf-8").replace("x: int", "x: float"), encoding="utf-8")
        edited = run([snakehead, "check", "--no-ast-compare", "--record", str(rec), "--show-inferred", "double.py"], cwd=t)
        if edited.returncode != 0 or "def double(x: float) -> float" not in edited.stdout:
            print(f"FAIL record: an edited hint with a recorded result\n{edited.stdout}{edited.stderr}")
            return 1
    return 0


LENS = '''from shapes import Point


class Lens(Point):
    def __init__(self, z):
        super().__init__()
        self.zoom = z
        self.level = 3
        self.count = 0

    def step(self):
        self.count += 1
        self.zoom += 0.5


def widen(p, by):
    p.zoom += by
    p.title = "wide"
    return p.zoom


def main():
    lens = Lens(2.0)
    lens.step()
    print(widen(lens, 1.5), lens.level, lens.count, lens.title)
    print(widen(Point(), 0.25))


if __name__ == "__main__":
    main()
'''

LENS_INFERRED = """lens.py:5: def Lens.__init__(self, z: float) -> None
lens.py:11: def Lens.step(self) -> None
lens.py:16: def widen(p: Point, by: float) -> float
lens.py:22: def main() -> None
"""


def host_test(snakehead: str) -> int:
    """Host properties with setters (tests/hosts/attrs) in a program without hints: `self.zoom = z`
    in an __init__ sets the host's property (z is a float, and no field `zoom` is inferred), and
    `p.zoom += by` gives p the host class."""
    attrs = (ROOT / "tests" / "hosts" / "attrs").as_posix()
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        (t / "snakehead.build").write_text(f'build(runner="shapes::run_program")\nsources("{attrs}/shapes.cppm")\n'
                                       f'stubgen_files("{attrs}/shapes.snkstub")\n', encoding="utf-8")
        (t / "lens.py").write_text(LENS, encoding="utf-8")
        r = run([snakehead, "check", "--no-ast-compare", "--show-inferred", "lens.py"], cwd=t)
        shown = "".join(ln + "\n" for ln in r.stdout.splitlines() if not ln.endswith(": ok"))
        if r.returncode != 0 or shown != LENS_INFERRED:
            print(f"FAIL host properties: --show-inferred\n{r.stdout}{r.stderr}")
            return 1
        ann = run([snakehead, "check", "--no-ast-compare", "--emit-annotated", "lens.py"], cwd=t)
        (t / "annotated").mkdir()
        (t / "annotated" / "lens.py").write_bytes(ann.stdout.encode("utf-8"))
        again = run([snakehead, "check", "--no-ast-compare", "--project", str(t / "snakehead.build"), str(t / "annotated" / "lens.py")])
        if ann.returncode != 0 or again.returncode != 0:
            print(f"FAIL host properties: the annotated source is not accepted\n{ann.stderr}{again.stderr}")
            return 1
    return 0


UNCALLED = '''def used(x):
    return x + 1


def unused(x):
    return x.missing()


def main():
    print(used(1))


if __name__ == "__main__":
    main()
'''


def uncalled_test(snakehead: str) -> int:
    """D7: an unannotated function never called is a warning, and is not compiled."""
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        (t / "uncalled.py").write_text(UNCALLED, encoding="utf-8")
        r = run([snakehead, "check", "--no-ast-compare", "uncalled.py"], cwd=t)
        if r.returncode != 0 or "warning: unused is never called" not in r.stderr:
            print(f"FAIL uncalled: expected a warning\n{r.stderr}")
            return 1
        # in both forms: a header and a source (the default), or an interface and an implementation unit
        for flags, files in (([], ("uncalled.hpp", "uncalled.cpp")), (["--modules"], ("uncalled.cppm", "uncalled.impl.cpp"))):
            out = t / ("modules" if flags else "header")
            out.mkdir()
            c = run([snakehead, "cpp", "uncalled.py", *flags, "-o", str(out)], cwd=t)
            cpp = "".join((out / f).read_text(encoding="utf-8") for f in files) if c.returncode == 0 else ""
            compiled = any("unused" in ln and not ln.strip().startswith("//") for ln in cpp.splitlines())
            if c.returncode != 0 or not cpp or compiled:
                print(f"FAIL uncalled {' '.join(flags) or 'header form'}: expected no C++ for unused\n{c.stderr}")
                return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
