"""Programs that must stop with a given message (runtime checks that CPython has no twin of).

Each tests/expect/*/*.py starts with `# expect: TEXT`: built with snakehead (its directory's
snakehead.build), it must exit unsuccessfully with TEXT in its stderr.

    python tests/expect_test.py [--cc clang] [--snakehead PATH]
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
    args = ap.parse_args()
    failed = 0
    files = sorted((ROOT / "tests" / "expect").glob("*/*.py"))
    for f in files:
        m = re.match(r"# expect: (.*)", f.read_text(encoding="utf-8").splitlines()[0])
        if not m:
            print(f"FAIL {f.name}: no `# expect: TEXT` line")
            failed += 1
            continue
        out = ROOT / "build" / "expect" / args.cc.split("=")[0]
        b = subprocess.run([str(args.snakehead), "build", str(f), "--cc", args.cc, "-o", str(out)], capture_output=True, text=True)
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
    print(f"{len(files) - failed} of {len(files)} expected stops")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
