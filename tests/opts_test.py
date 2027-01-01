# SPDX-License-Identifier: MIT
"""The rewrites of the HIR (docs/design/hir-opt.md): tests/opts/*.py against their *.txt, the
expected `snakehead check --report=rewrites` output (each rewrite, and each candidate left and why); the switches; and
that no verdict of the checker's depends on them.

    python tests/opts_test.py [--update] [--snakehead PATH]
"""
import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# sum() of a comprehension allocates a list where it is written, whether it is rewritten or not
CLAIM = """from snakehead.pragma import noalloc


@noalloc
def total(xs: list[int]) -> bool:
    return len([x for x in xs]) > 2


print(total([1]))
"""


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--update", action="store_true")
    args = ap.parse_args()
    failed = 0

    def check(file: Path, *options: str, no_opt: str = "") -> tuple[int, str]:
        r = subprocess.run([str(args.snakehead), "check", "-X", "no-ast-compare", '--config=lints.cpython-may-diff="off"', *options, str(file)],
                           capture_output=True, text=True, env={**os.environ, "SNAKEHEAD_NO_OPT": no_opt, "SNAKEHEAD_INLINE": "1" if file.name == "inline.py" else "0"})
        lines = (r.stdout + r.stderr).splitlines()
        return r.returncode, "".join(line + "\n" for line in lines if not line.endswith(": ok"))

    def expect(what: str, ok: bool, got: str) -> None:
        nonlocal failed
        if not ok:
            failed += 1
            print(f"FAIL {what}\n{got}")

    files = sorted((ROOT / "tests" / "opts").glob("*.py"))
    for f in files:
        code, got = check(f, "--report=rewrites")
        expected = f.with_suffix(".txt")
        if args.update:
            expected.write_text(got, encoding="utf-8", newline="\n")
        else:
            expect(f.name, code == 0 and got == expected.read_text(encoding="utf-8"), got)

    # the switches: the command line, the environment under it, the project file under both
    with tempfile.TemporaryDirectory() as tmp:
        d = Path(tmp)
        both = d / "both.py"
        both.write_text("def f(xs: list[int]) -> int:\n    if not False:\n        xs = xs[1:]\n    return sum([x for x in xs])\n\n\nprint(f([1]))\n", encoding="utf-8")

        def ran(project: str, *options: str, no_opt: str = "") -> str:
            (d / "snakehead.toml").write_text(project, encoding="utf-8")
            code, got = check(both, "--report=rewrites", *options, no_opt=no_opt)
            met = {line.split(": ")[1] for line in got.splitlines()} if code == 0 else set()
            return " ".join(n for n in ("simplify", "fuse") if n in met) if code == 0 else got
        plain = '\n'
        for want, got in [
            ("simplify fuse", ran(plain)),
            ("", ran(plain, "-X", "no-opt")),
            ("simplify", ran(plain, "-X", "no-opt=fuse")),
            ("", ran(plain, "-X", "no-opt=fuse,simplify")),
            ("", ran(plain, no_opt="1")),
            ("fuse", ran(plain, no_opt="simplify")),
            ("simplify", ran(plain, "-X", "no-opt=fuse", no_opt="1")),
            ("", ran('[build]\nopt = false\n')),
            ("fuse", ran('[build]\nopt = ["fuse"]\n')),
            ("simplify", ran('[build]\nopt = false\n', no_opt="fuse")),
            ("simplify fuse", ran('[build]\nopt = true\n')),
        ]:
            expect("switches", got == want, f"want {want!r}, got {got!r}")
        for got in (ran(plain, "-X", "no-opt=fuze"), ran(plain, no_opt="fuze"), ran('[build]\nopt = ["fuze"]\n')):
            expect("an unknown name", 'there is no rewrite "fuze" (inline, simplify, literals, spread, fuse' in got, got)

        claim = d / "claim.py"
        claim.write_text(CLAIM, encoding="utf-8")
        (d / "snakehead.toml").write_text(plain, encoding="utf-8")
        with_, without = check(claim), check(claim, "-X", "no-opt")
        expect("@noalloc", with_ == without and with_[0] == 1 and "@noalloc" in with_[1], with_[1] + without[1])

    print(f"{len(files)} reports of rewrites, the switches and the verdicts: {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
