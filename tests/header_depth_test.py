"""The header form's includes nest two deep, not as deep as the chain of imports (COMPILER.md
"The header form"): a chain of 250 modules, each importing the one before it, is generated with
`snakehead cpp --no-modules`, and each source's includes are followed as the preprocessor follows
them (`#pragma once`) to their deepest nesting. clang stops at 200 nested includes, so a header
that included the header of each module it imports, and nothing more, made this chain fail to
build (`#include nested too deeply`).

With --cc the chain is also built (`snakehead build --no-modules --cc CC`) and run: slow, a
compile for each module.

    python tests/header_depth_test.py [--snakehead PATH] [-n MODULES] [--cc clang|gcc|msvc]
"""
from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

INCLUDE = re.compile(r'^\s*#\s*include\s+"([^"]+)"', re.M)


def generate(src: Path, n: int) -> Path:
    """mod_0 .. mod_{n-1}, each importing the one before it, and main.py importing the last."""
    src.mkdir(parents=True)
    (src / "mod_0.py").write_text("class Link0:\n    def depth(self) -> int:\n        return 0\n", encoding="utf-8")
    for k in range(1, n):
        (src / f"mod_{k}.py").write_text(
            f"from mod_{k - 1} import Link{k - 1}\n\n\n"
            f"class Link{k}(Link{k - 1}):\n    def depth(self) -> int:\n        return {k}\n", encoding="utf-8")
    main = src / "main.py"
    main.write_text(f"from mod_{n - 1} import Link{n - 1}\n\n\ndef main() -> None:\n    print(Link{n - 1}().depth())\n\n\n"
                    "if __name__ == \"__main__\":\n    main()\n", encoding="utf-8")
    return main


def deepest(files: dict[str, str], name: str) -> int:
    """The deepest nesting of the generated headers [name] includes, as the preprocessor opens
    them: a header with `#pragma once` is opened once per translation unit. [files]: the
    generated files' texts by name."""
    opened: set[str] = set()

    def visit(f: str, depth: int) -> int:
        text = files.get(f)
        if text is None:
            return depth - 1  # not a generated file (the runtime's, a host's)
        if "#pragma once" in text:
            if f in opened:
                return depth - 1
            opened.add(f)
        return max([depth] + [visit(i, depth + 1) for i in INCLUDE.findall(text)])

    return visit(name, 0)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "bin" / "main.exe")
    ap.add_argument("-n", type=int, default=250, help="modules in the chain (default 250)")
    ap.add_argument("--cc", help="also build the chain with this toolchain and run it")
    args = ap.parse_args()
    work = Path(tempfile.mkdtemp(prefix="snakehead_depth_"))
    try:
        main_py = generate(work / "src", args.n)
        out = work / "cpp"
        r = subprocess.run([str(args.snakehead), "cpp", str(main_py), "--no-modules", "-o", str(out)],
                           capture_output=True, text=True, stdin=subprocess.DEVNULL)
        if r.returncode != 0:
            print(f"FAIL snakehead cpp --no-modules:\n{r.stdout}{r.stderr}")
            return 1
        files = {p.name: p.read_text(encoding="utf-8") for p in out.iterdir() if p.suffix in (".hpp", ".cpp")}
        depths = {s: deepest(files, s) for s in files if s.endswith(".cpp")}
        sources = sorted(depths)
        worst = max(sources, key=lambda s: depths[s])
        depth = depths[worst]
        ok = depth <= 2
        print(f"{'ok' if ok else 'FAIL'}: {len(sources)} sources, the deepest nesting of generated headers {depth} ({worst})")
        if args.cc:
            r = subprocess.run([str(args.snakehead), "run", str(main_py), "--no-modules", "--cc", args.cc,
                                "-o", str(work / "build")], capture_output=True, text=True, stdin=subprocess.DEVNULL)
            built = r.returncode == 0 and r.stdout.strip() == str(args.n - 1)
            print(f"{'ok' if built else 'FAIL'}: snakehead run --no-modules --cc {args.cc}"
                  + ("" if built else f"\n{r.stdout[-2000:]}{r.stderr[-2000:]}"))
            ok = ok and built
        return 0 if ok else 1
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
