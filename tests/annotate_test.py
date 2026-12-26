# SPDX-License-Identifier: MIT
"""snakehead annotate: type inference writes the hints into the
source.

For each program of tests/infer, a copy is annotated, and then:

- it passes `mypy --strict`;
- `snakehead cpp` writes the same C++ for it as for the program without hints (comments and
  place-named temporaries aside);
- a second `snakehead annotate` changes nothing (`--check` passes);
- only lines that get a hint changed (a def's header, an assignment) and the imports the hints
  need were added (collections.abc's, and `from __future__ import annotations` where a hint
  names a class defined below): every other line is byte-identical.

Then --check and --diff on a program without hints, and the record of written hints (D6,
snakehead.hints beside the project file): a new call with a new type re-infers a recorded hint the
user left as it was, and a hint the user edited is fixed.

    python tests/annotate_test.py [--snakehead PATH]
"""
from __future__ import annotations

import argparse
import difflib
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CASES = ROOT / "tests" / "infer"


def run(cmd: list[str], cwd: Path | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, capture_output=True, text=True, cwd=cwd)


def code_lines(d: Path) -> list[str]:
    out = []
    for f in sorted(d.iterdir()):
        if f.suffix in (".cppm", ".cpp", ".hpp"):
            out.append(f"== {f.name}")
            for ln in f.read_text(encoding="utf-8").splitlines():
                s = ln.strip()
                if s and not s.startswith("//"):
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


HINTED = re.compile(r"^\s*((async\s+)?def\s|[A-Za-z_][\w.]*\s*(:[^=]*)?=)")


def only_hint_lines(before: bytes, after: bytes) -> str | None:
    """None when every changed line is a def header or an assignment (or the added import);
    else the first line that changed otherwise."""
    a = before.split(b"\n")
    b = after.split(b"\n")
    sm = difflib.SequenceMatcher(a=a, b=b, autojunk=False)
    for op, i1, i2, j1, j2 in sm.get_opcodes():
        if op == "equal":
            continue
        for ln in a[i1:i2]:
            text = ln.decode("utf-8")
            if not HINTED.match(text) and not text.strip().startswith(("*", ")", "]")) and text.strip():
                return f"changed line: {text!r}"
        if op == "insert":
            for ln in b[j1:j2]:
                text = ln.decode("utf-8")
                if not text.startswith(("from collections.abc import", "from __future__ import annotations")):
                    return f"inserted line: {text!r}"
    return None


def types_imported(snakehead: str) -> int:
    """A class that a dynamic module's types name and it does not import: imported for the types alone."""
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        (t / "shapes.py").write_text("# snakehead: dynamic\nclass Ship:\n    def __init__(self, x):\n        self.x = x\n")
        (t / "use.py").write_text("# snakehead: dynamic\nimport math\n\n\ndef move(s, n):\n    s.x += n\n    return math.gcd(s.x, 4)\n")
        (t / "main.py").write_text("# snakehead: dynamic\nimport use\nimport shapes\n\nprint(use.move(shapes.Ship(1), 3))\n")
        shown = run([snakehead, "check", "--show-inferred", "main.py"], cwd=t).stdout
        run([snakehead, "annotate", "main.py"], cwd=t)
        want = ("from __future__ import annotations\n# snakehead: dynamic\nimport math\nfrom typing import TYPE_CHECKING\n\n"
                "if TYPE_CHECKING:\n    from shapes import Ship\n\n\n"
                "def move(s: Ship, n: int) -> int:\n    s.x += n\n    return math.gcd(s.x, 4)\n")
        again = run([snakehead, "annotate", "--check", "main.py"], cwd=t)
        ran = run([sys.executable, "main.py"], cwd=t).stdout
        if (t / "use.py").read_text() != want or "def move(s: Ship, n: int) -> int" not in shown or again.returncode != 0 or ran != "4\n":
            print(f"FAIL types_imported:\n{(t / 'use.py').read_text()}\n{shown}{again.stdout}{again.stderr}{ran}")
            return 1
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    args = ap.parse_args()
    snakehead = str(args.snakehead)
    failed = 0
    programs = sorted(CASES.glob("*.py"))
    for p in programs:
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            (t / "src").mkdir()
            f = t / "src" / p.name
            shutil.copyfile(p, f)
            before = f.read_bytes()
            r = run([snakehead, "annotate", p.name], cwd=f.parent)
            if r.returncode != 0:
                print(f"FAIL {p.name}: annotate failed\n{r.stderr}")
                failed += 1
                continue
            after = f.read_bytes()
            problems = []
            ok, out = mypy(f)
            if not ok:
                problems.append("mypy --strict:\n    " + out.replace("\n", "\n    "))
            (t / "a").mkdir()
            (t / "b").mkdir()
            ra = run([snakehead, "cpp", str(p), "-o", str(t / "a")])
            rb = run([snakehead, "cpp", str(f), "-o", str(t / "b")])
            if ra.returncode != 0 or rb.returncode != 0:
                problems.append(f"snakehead cpp failed\n{ra.stderr}{rb.stderr}")
            elif code_lines(t / "a") != code_lines(t / "b"):
                problems.append("the C++ of P and of annotate(P) differ")
            again = run([snakehead, "annotate", "--check", p.name], cwd=f.parent)
            if again.returncode != 0 or f.read_bytes() != after:
                problems.append(f"a second annotate would change it\n{again.stdout}{again.stderr}")
            moved = only_hint_lines(before, after)
            if moved:
                problems.append(moved)
            if problems:
                print(f"FAIL {p.name}: " + "; ".join(problems))
                failed += 1
    failed += check_and_diff(snakehead)
    failed += record(snakehead)
    failed += types_imported(snakehead)
    total = len(programs) + 3
    print(f"{total - failed} of {total} annotate tests as expected")
    return 1 if failed else 0


DOUBLE = '''def double(x):
    return x * 2


def main():
    print(double(2))


if __name__ == "__main__":
    main()
'''


def check_and_diff(snakehead: str) -> int:
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        f = t / "double.py"
        f.write_text(DOUBLE, encoding="utf-8")
        c = run([snakehead, "annotate", "--check", "double.py"], cwd=t)
        d = run([snakehead, "annotate", "--diff", "double.py"], cwd=t)
        untouched = f.read_text(encoding="utf-8") == DOUBLE
        if c.returncode != 1 or "would annotate double.py" not in c.stdout:
            print(f"FAIL --check: expected exit 1 and the file listed\n{c.stdout}{c.stderr}")
            return 1
        if d.returncode != 1 or "+def double(x: int) -> int:" not in d.stdout or not untouched:
            print(f"FAIL --diff: expected the change printed and the file left as it is\n{d.stdout}{d.stderr}")
            return 1
        if (t / "snakehead.hints").exists():
            print("FAIL --check/--diff wrote the record")
            return 1
    return 0


def record(snakehead: str) -> int:
    """D6: snakehead.hints beside the project file (here, beside the program)."""
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        f = t / "double.py"
        f.write_text(DOUBLE, encoding="utf-8")

        def annotate() -> subprocess.CompletedProcess[str]:
            return run([snakehead, "annotate", "double.py"], cwd=t)

        def has(line: str) -> bool:
            return line in f.read_text(encoding="utf-8")

        steps: list[str] = []
        r = annotate()
        if r.returncode != 0 or not has("def double(x: int) -> int:") or not (t / "snakehead.hints").exists():
            steps.append(f"first annotate\n{r.stderr}")
        # a new call with a new type: the recorded hints, unedited, follow it
        f.write_text(f.read_text(encoding="utf-8").replace("double(2))", "double(2.5))"), encoding="utf-8")
        b = run([snakehead, "build", "double.py", "-o", str(t / "build")], cwd=t)
        r = annotate()
        if b.returncode != 0 or r.returncode != 0 or not has("def double(x: float) -> float:"):
            steps.append(f"re-inferred recorded hints\n{b.stderr}{r.stderr}")
        # the user edits one: it is theirs now (fixed); the result, still recorded, follows the calls
        f.write_text(f.read_text(encoding="utf-8").replace("x: float", "x: int").replace("double(2.5))", "double(3))"), encoding="utf-8")
        r = annotate()
        rec = (t / "snakehead.hints").read_text(encoding="utf-8")
        if r.returncode != 0 or not has("def double(x: int) -> int:") or "double(x)" in rec:
            steps.append(f"an edited hint is fixed\n{r.stderr}\n{rec}")
        f.write_text(f.read_text(encoding="utf-8").replace("double(3))", "double(3.5))"), encoding="utf-8")
        r = annotate()
        if r.returncode == 0:
            steps.append("a fixed hint was rewritten instead of rejecting the call")
        if steps:
            print("FAIL record: " + "; ".join(steps))
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
