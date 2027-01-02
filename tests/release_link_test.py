# SPDX-License-Identifier: MIT
"""A release build links and runs, whichever way it is linked: with link-time optimisation (clang with lld), without the debug
information (whose flags go to the linker too), and without link-time optimisation; and in directories whose names have a space, or
a letter that is not ASCII, which the linker is given in its flags as well (the cache of the optimisation).

    python tests/release_link_test.py [--cc clang] [--snakehead PATH]

For a system whose linker no other test uses: clang on Windows links a release by lld-link's ThinLTO.
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROGRAM = '''import hashlib
import json


def main() -> None:
    try:
        raise ValueError(json.dumps({"n": sum(i * i for i in range(4))}))
    except ValueError as e:
        print(e, hashlib.sha256(b"snakehead").hexdigest()[:8], 2 ** 100)


main()
'''
PRINTS = '{"n": 14} 304e39e5 1267650600228229401496703205376\n'
# (what, the options, the environment, the directory of the program and its build, the cache's)
WAYS: list[tuple[str, list[str], dict[str, str], str, str]] = [
    ("as it is", [], {}, "a", "cache"),
    ("without debug information", ['--config=profile.release.debug="none"'], {}, "b", "cache"),
    ("without link-time optimisation", [], {"SNAKEHEAD_LTO": "0"}, "c", "cache"),
    ("in a directory with a space", [], {}, "d d", "cache d"),
    ("in a directory with a letter that is not ASCII", [], {}, "\xe9", "cache"),
    ("with such a directory for the cache", [], {}, "f", "cache \xe9"),
    ("with both", [], {}, "\xe9 \u65e5\u672c", "cache \u65e5\u672c")]


def ends(text: str, most: int = 3000) -> str:
    """The beginning and the end: a linker that crashes says why first, and then pages of addresses"""
    return text if len(text) <= 2 * most else f"{text[:most]}\n[...]\n{text[-most:]}"


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    a = ap.parse_args()
    failed = 0
    with tempfile.TemporaryDirectory(prefix="snk_link_", ignore_cleanup_errors=True) as tmp:
        for what, options, more, place, cache in WAYS:
            directory = Path(tmp, place)
            directory.mkdir()
            (directory / "program.py").write_text(PROGRAM, encoding="utf-8")
            env = {**os.environ, **more, "SNAKEHEAD_CACHE_DIR": str(Path(tmp, cache))}
            r = subprocess.run([str(a.snakehead), "run", "program.py", "--native", "--release", "--cc", a.cc, *options, "--build-dir", "build"],
                               cwd=directory, env=env, capture_output=True, encoding="utf-8", errors="replace")
            ok = r.returncode == 0 and r.stdout == PRINTS
            failed += not ok
            print(f"{'ok  ' if ok else 'FAIL'} a release by {a.cc} {what}" + ("" if ok else f": exit status {r.returncode}\n{r.stdout[-500:]}{ends(r.stderr)}"), flush=True)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
