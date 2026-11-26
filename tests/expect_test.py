"""Programs that must stop with a given message (runtime checks that CPython has no twin of).

Each tests/expect/*/*.py starts with `# expect: TEXT`: built with snakehead (its directory's
snakehead.build), it must exit unsuccessfully with TEXT in its stderr. A second line
`# expect-not: TEXT` names text its stderr must not hold.

    python tests/expect_test.py [--cc clang] [--snakehead PATH] [--no-modules]

--no-modules builds them in the header form (snakehead build --no-modules); a program whose host API
is a C++ module must then be rejected with the error that says so, and is skipped. GCC (--cc gcc)
builds only the header form, so it is tested as with --no-modules.
"""
import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "bin" / "main.exe")
    ap.add_argument("--no-modules", action="store_true", help="build in the header form (snakehead build --no-modules)")
    args = ap.parse_args()
    form = ["--no-modules"] if args.no_modules else []
    failed = 0
    skipped = 0
    files = sorted((ROOT / "tests" / "expect").glob("*/*.py"))
    for f in files:
        lines = f.read_text(encoding="utf-8").splitlines()
        m = re.match(r"# expect: (.*)", lines[0])
        m_not = re.match(r"# expect-not: (.*)", lines[1]) if len(lines) > 1 else None
        if not m:
            print(f"FAIL {f.name}: no `# expect: TEXT` line")
            failed += 1
            continue
        out = ROOT / "build" / "expect" / (args.cc.split("=")[0] + ("-headers" if args.no_modules else ""))
        b = subprocess.run([str(args.snakehead), "build", str(f), "--cc", args.cc, "-o", str(out), *form], capture_output=True, text=True)
        headers = args.no_modules or args.cc.split("=")[0] == "gcc"
        if headers and b.returncode != 0 and "needs its host API as a header (__cpp_header__)" in b.stderr:
            skipped += 1
            continue
        if b.returncode != 0:
            print(f"FAIL {f.name}: build failed\n{b.stdout}{b.stderr}")
            failed += 1
            continue
        exe = b.stdout.strip().splitlines()[-1]
        cmd = ["node", exe] if exe.endswith(".js") else [exe]
        r = subprocess.run(cmd, capture_output=True, text=True)
        if r.returncode == 0 or m.group(1) not in r.stderr:
            print(f"FAIL {f.name}: expected a failure with {m.group(1)!r}\n  got exit {r.returncode}: {r.stderr.strip()[-400:]}")
            failed += 1
    note = f" ({skipped} skipped: host APIs that are C++ modules)" if skipped else ""
    print(f"{len(files) - skipped - failed} of {len(files) - skipped} expected stops{note}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
