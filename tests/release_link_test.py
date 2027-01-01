# SPDX-License-Identifier: MIT
"""A release build links and runs, whichever way it is linked: with link-time optimisation (clang with lld), without the debug
information (whose flags go to the linker too), and without link-time optimisation.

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
WAYS: list[tuple[str, list[str], dict[str, str]]] = [
    ("as it is", [], {}), ("without debug information", ["--debug=none"], {}), ("without link-time optimisation", [], {"SNAKEHEAD_LTO": "0"})]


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
        program = Path(tmp, "program.py")
        program.write_text(PROGRAM, encoding="utf-8")
        for i, (what, options, more) in enumerate(WAYS):
            env = {**os.environ, **more, "SNAKEHEAD_CACHE_DIR": str(Path(tmp, "cache"))}
            r = subprocess.run([str(a.snakehead), "run", str(program), "--native", "--release", "--cc", a.cc, *options, "--build-dir", str(Path(tmp, f"build{i}"))],
                               cwd=tmp, env=env, capture_output=True, encoding="utf-8", errors="replace")
            ok = r.returncode == 0 and r.stdout == PRINTS
            failed += not ok
            print(f"{'ok  ' if ok else 'FAIL'} a release by {a.cc} {what}" + ("" if ok else f": exit status {r.returncode}\n{r.stdout[-500:]}{ends(r.stderr)}"), flush=True)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
