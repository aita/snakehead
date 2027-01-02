# SPDX-License-Identifier: MIT
"""The mode of each module in a VM image (compiler/ocaml/src/vm/vmgen.ml, put_modes): every module of a program by its name, as the module, the
command line or the project file says it; a module that is loaded while a program runs is in python mode whatever it says. A VM refuses an image
of another version, which has no such table, and one with a mode that it does not know. And what a function does goes by its own module's mode
where the code of it stands in a function of another module.

    python tests/image_modes_test.py [--snakehead PATH]
"""
from __future__ import annotations

import argparse
import os
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

from image_listing import read_image

ROOT = Path(__file__).resolve().parent.parent

TYPED = '''
def half(x: float) -> float:
    return x


def zero() -> list[float]:
    xs: list[float] = [0]
    return xs
'''
DYNAMIC = '''# snakehead: mode=python
def zero():
    xs: list[float] = [0]
    return xs


def same(x: float):
    return x
'''
MAIN = '''import dynamic
import typed

print(dynamic.zero(), dynamic.same(2), typed.half(0.5), len(typed.zero()))
'''


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    snakehead = str(ap.parse_args().snakehead.resolve())
    shvm = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py")], check=True, capture_output=True, text=True).stdout.split("\n")[-2]
    bad = 0

    def expect(what: str, got: object, want: object) -> None:
        nonlocal bad
        ok = got == want
        bad += not ok
        print(f"{'ok' if ok else 'FAIL'} {what}" + ("" if ok else f": {got!r}, expected {want!r}"))

    with tempfile.TemporaryDirectory() as t:
        d = Path(t)
        for name, text in (("typed", TYPED), ("dynamic", DYNAMIC), ("prog", MAIN), ("loaded", "# snakehead: mode=snakehead\nn = 1\n")):
            (d / f"{name}.py").write_text(text, encoding="utf-8")

        def image(source: str, *argv: str, **env: str) -> bytes:
            out = d / "out.shbc"
            subprocess.run([snakehead, "build", "--vm", source, "-o", str(out), *argv], cwd=d, check=True, capture_output=True, env={**os.environ, **env})
            return out.read_bytes()

        def own(data: bytes) -> dict[str, str]:
            return {m: mode for m, mode in read_image(data).modes.items() if m in ("prog", "typed", "dynamic", "loaded")}

        good = image("prog.py")
        expect("as the modules say it", own(good), {"typed": "snakehead", "dynamic": "python", "prog": "snakehead"})
        expect("every module of the program", set(read_image(good).modes) >= {f.name.split(".")[0] for f in read_image(good).funcs if f.name.startswith(("prog.", "typed.", "dynamic."))}, True)
        expect("--mode=python", own(image("prog.py", "--mode=python")), dict.fromkeys(("typed", "dynamic", "prog"), "python"))
        (d / "snakehead.toml").write_text('[[overrides]]\nmodule = "typed"\nmode = "python"\n', encoding="utf-8")
        expect("[[overrides]] of the project file", own(image("prog.py")), {"typed": "python", "dynamic": "python", "prog": "snakehead"})
        (d / "snakehead.toml").unlink()
        expect("a module to load", own(image("loaded.py", "--lib")), {"loaded": "python"})

        def run(data: bytes) -> tuple[int, str]:
            (d / "run.shbc").write_bytes(data)
            r = subprocess.run([shvm, str(d / "run.shbc")], capture_output=True, text=True)
            return r.returncode, r.stdout + r.stderr

        want = "[0] 2 0.5 1\n"
        for inline in ("0", "1"):
            expect(f"what it prints, SNAKEHEAD_VM_INLINE={inline}", run(image("prog.py", SNAKEHEAD_VM_INLINE=inline)), (0, want))
        code, said = run(good[:4] + struct.pack("<H", struct.unpack_from("<H", good, 4)[0] - 1) + good[6:])
        expect("an image of the version before", (code != 0, "an image of another version" in said), (True, True))
        mode = struct.pack("<I", 7) + b"dynamic" + struct.pack("<I", 6)
        code, said = run(good.replace(mode + b"python", mode + b"pythom"))
        expect("a mode that is not known", (code != 0, "the module dynamic is in a mode that this VM does not know: pythom" in said), (True, True))
    print("image modes: ok" if bad == 0 else f"image modes: {bad} failed")
    return bad != 0


if __name__ == "__main__":
    sys.exit(main())
