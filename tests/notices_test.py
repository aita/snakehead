# SPDX-License-Identifier: MIT
"""THIRD-PARTY-NOTICES.txt beside a built program.

`snakehead build` writes the file beside the executable on every build: the runtime's
runtime/THIRD-PARTY-NOTICES.txt, then the project file's notices in [host] files. Each toolchain
given builds tests/cases/notices.py twice, alone and in a project with a notices in [host] file, and
the file beside the executable must be the runtime's, then the runtime's followed by the
project's. The copies of the runtime's text must be current (tools/notices.py --check).

    python tests/notices_test.py [--cc clang] [--cc wasm] [--snakehead PATH]

--target=wasm (Emscripten) is skipped, and says so, when emcc is not on PATH (the snakehead CI
has no Emscripten).
"""
from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from oracle import compiled_by

ROOT = Path(__file__).resolve().parent.parent
PROGRAM = ROOT / "tests" / "cases" / "notices.py"
RUNTIME_NOTICES = ROOT / "runtime" / "THIRD-PARTY-NOTICES.txt"
HOST_NOTICES = "Third-party notices: a host of this test\n\nNothing to see here.\n"


def _text(path: Path) -> str:
    return path.read_bytes().decode("utf-8").replace("\r\n", "\n")


def _built(snakehead: Path, cc: str, src: Path, out: Path) -> tuple[Path | None, str]:
    """Build src into out; the program file (.exe, or .js for wasm) and the build's stderr."""
    r = subprocess.run([str(snakehead), "build", str(src), *compiled_by(cc), "--build-dir", str(out)],
                       capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if r.returncode != 0:
        return None, r.stdout + r.stderr
    found = sorted(out.rglob(f"{src.stem}.js" if cc == "wasm" else f"{src.stem}.exe")) or \
        sorted(p for p in out.rglob(src.stem) if p.is_file())
    return (found[0] if found else None), r.stderr


def too_long() -> list[str]:
    """The pieces notices.cpp has the text in that MSVC does not take: it cuts a string literal at
    16,380 bytes (C2026)."""
    parts = re.findall(r'R"notice\((.*?)\)notice"', _text(ROOT / "runtime" / "src" / "notices.cpp"), re.S)
    if not parts:
        return ["notices.cpp: no text found"]
    return [f"notices.cpp: its literal {k} has {n} bytes, and MSVC takes 16380"
            for k, part in enumerate(parts, 1) if (n := len(part.encode())) > 16380]


def check(snakehead: Path, cc: str) -> list[str]:
    fails = []
    runtime = _text(RUNTIME_NOTICES)
    with tempfile.TemporaryDirectory() as tmp:
        alone = Path(tmp) / "alone"
        alone.mkdir()
        shutil.copy(PROGRAM, alone / PROGRAM.name)
        project = Path(tmp) / "project"
        project.mkdir()
        shutil.copy(PROGRAM, project / PROGRAM.name)
        (project / "HOST-NOTICES.txt").write_text(HOST_NOTICES, newline="\n")
        (project / "snakehead.toml").write_text('[host]\nnotices = ["HOST-NOTICES.txt"]\n')
        cases = ((alone, runtime, "the runtime's"),
                 (project, runtime + "\n" + HOST_NOTICES, "the runtime's, then the project's"))
        for where, expected, what in cases:
            exe, log = _built(snakehead, cc, where / PROGRAM.name, where / "build")
            if exe is None:
                fails.append(f"{cc} {where.name}: the build failed or wrote no program\n{log}")
                continue
            notices = exe.parent / "THIRD-PARTY-NOTICES.txt"
            if not notices.is_file():
                fails.append(f"{cc} {where.name}: no THIRD-PARTY-NOTICES.txt beside {exe.name}")
            elif _text(notices) != expected:
                fails.append(f"{cc} {where.name}: THIRD-PARTY-NOTICES.txt beside {exe.name} is not {what} text")
            if "warning" in log:
                fails.append(f"{cc} {where.name}: the build warned\n{log}")
    return fails


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--cc", action="append", help="a toolchain to build with (default: clang)")
    args = ap.parse_args()
    fails = too_long()
    current = subprocess.run([sys.executable, str(ROOT / "tools" / "notices.py"), "--check"], capture_output=True, text=True)
    if current.returncode != 0:
        fails.append((current.stdout + current.stderr).strip())
    checked = 0
    for cc in args.cc or ["clang"]:
        if cc == "wasm" and shutil.which("emcc") is None:
            print("skipped --target=wasm: emcc is not on PATH")
            continue
        fails += check(args.snakehead, cc)
        checked += 1
    for f in fails:
        print("FAIL", f)
    print(f"{checked} toolchain(s): {'notices files as expected' if not fails else f'{len(fails)} failure(s)'}")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
