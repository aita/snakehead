# SPDX-License-Identifier: MIT
"""The header form's includes do not nest with the chain of imports (COMPILER.md "The header
form"): a chain of 250 modules, each importing the one before it, is generated with
`snakehead emit cpp --cxx-modules=off`, and each source's includes are followed as the preprocessor follows
them (`#pragma once`) to their deepest nesting, which is 1: the generated headers are opened one
level below the source. clang stops at 200 nested includes, so a header that included the header
of each module it imports, and nothing more, made this chain fail to build (`#include nested too
deeply`).

With --cc the chain is also built (`snakehead build --cxx-modules=off --cc CC`) and run: slow, a
compile for each module. Since each source includes the headers of its import closure first, it
would not notice a header that lacks an include of its own, so with --cc clang or gcc every
header of a short chain (the chain's own headers would nest as deep as it is long) is also
compiled alone, first in an otherwise empty source (`-fsyntax-only`).

--layout CC checks which functions the generated header holds (the header form's layout, COMPILER.md
"The header form"): a class's member functions are defined out of line, in the module's source,
in a dev build, in a release build with link-time optimisation and in one with --separate-methods, and
stay in the header, inline, in another release build. GCC's release builds have no link-time
optimisation, and clang's have it where it finds ld.lld; it is skipped where the compiler is not found.

    python tests/header_depth_test.py [--snakehead PATH] [-n MODULES] [--cc clang|gcc|msvc]
    python tests/header_depth_test.py [--snakehead PATH] --layout gcc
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


def compilers(cc: str) -> str | None:
    """The C++ driver of toolchain [cc] ("clang", "gcc", with or without `=PATH`) when it is one
    this test can call directly, found on PATH, else None."""
    name = cc.split("=")[0]
    driver = {"clang": "clang++", "gcc": "g++"}.get(name)
    return shutil.which(driver) if driver else None


def standalone(snakehead: Path, cc: str, work: Path, modules: int = 6) -> list[str]:
    """The problems of the headers of a short chain compiled alone (`-fsyntax-only`, first in an
    otherwise empty source): a source includes its whole import closure first, so a header that
    lacks an include of its own would not be noticed there. The chain is short because a header
    alone nests as deep as the chain."""
    driver = compilers(cc)
    if driver is None:
        return [f"{cc}: no C++ driver of it on PATH"]
    main_py = generate(work / "src", modules)
    out = work / "cpp"
    r = subprocess.run([str(snakehead), "emit", "cpp", str(main_py), "--config=build.cxx-modules=false", "-o", str(out)],
                       capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if r.returncode != 0:
        return [f"snakehead emit cpp --cxx-modules=off:\n{r.stdout}{r.stderr}"]
    includes = [f"-I{out}", f"-I{ROOT / 'runtime' / 'include'}"]
    problems = []
    headers = sorted(out.glob("*.hpp"))
    for h in headers:
        src = work / f"alone_{h.stem}.cpp"
        src.write_text(f'#include "{h.name}"\n', encoding="utf-8")
        r = subprocess.run([driver, "-std=c++20", "-fsyntax-only", "-DSNAKEHEAD_NO_MODULES", *includes, str(src)],
                           capture_output=True, text=True, stdin=subprocess.DEVNULL)
        if r.returncode != 0:
            problems.append(f"{h.name} does not compile alone:\n{(r.stdout + r.stderr)[-1500:]}")
    print(f"{'FAIL' if problems else 'ok'}: {len(headers)} generated headers each compiled alone with {cc}")
    return problems


def layout(snakehead: Path, cc: str, work: Path) -> list[str]:
    """Where the member functions of a class are defined in the header form with [cc]: out of
    line (declared in the header, defined in the source) in a dev build, and inside the class, in
    the header, in a release build without link-time optimisation (Toolchain.lto: GCC's, and clang's without
    lld) unless --separate-methods asks for the source."""
    if compilers(cc) is None:
        print(f"skip: no C++ driver of {cc} on PATH")
        return []
    main_py = generate(work / "src", 2)
    problems = []
    for profile, options in (("--profile=dev", []), ("--release", []), ("--release", ["--config=profile.release.separate-methods=true"])):
        out = work / f"build{profile}{''.join(options)}"
        r = subprocess.run([str(snakehead), "build", str(main_py), "--cc", cc, profile, *options, "--build-dir", str(out)],
                           capture_output=True, text=True, stdin=subprocess.DEVNULL)
        if r.returncode != 0:
            problems.append(f"snakehead build {profile} --cc {cc}:\n{(r.stdout + r.stderr)[-1500:]}")
            continue
        # (clang's build says where it found no lld)
        plain = cc.startswith("gcc") or "without link-time optimisation" in r.stdout + r.stderr
        inside = profile == "--release" and not options and plain
        hpp = next(out.rglob("mod_1.hpp")).read_text(encoding="utf-8")
        cpp = next(out.rglob("mod_1.cpp")).read_text(encoding="utf-8")
        # (the body opens with its frame: a Function and the SNK_ macros, before the return)
        body_in_header = re.search(r"depth\(\)[^;{]*\{(?:[^{}]|\{[^{}]*\})*?return 1;", hpp) is not None
        defined_in_source = re.search(r"Link1::depth\(\)", cpp) is not None
        what = (f"{' '.join([profile, *options])} --cc {cc}: Link1::depth is " + ("in the header" if body_in_header else "not in the header")
                + (" and defined in the source" if defined_in_source else " and not defined in the source"))
        good = body_in_header == inside and defined_in_source != inside
        print(f"{'ok' if good else 'FAIL'}: {what}")
        if not good:
            problems.append(what + f"; expected it {'inside the class, in the header' if inside else 'out of line, in the source'}")
    return problems


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("-n", type=int, default=250, help="modules in the chain (default 250)")
    ap.add_argument("--cc", help="also build the chain with this toolchain and run it, and compile each header alone")
    ap.add_argument("--layout", metavar="CC", help="only check the header form's layout of member functions with this toolchain")
    args = ap.parse_args()
    work = Path(tempfile.mkdtemp(prefix="snakehead_depth_"))
    try:
        if args.layout:
            problems = layout(args.snakehead, args.layout, work)
            for p in problems:
                print(f"FAIL {p}")
            return 1 if problems else 0
        main_py = generate(work / "src", args.n)
        out = work / "cpp"
        r = subprocess.run([str(args.snakehead), "emit", "cpp", str(main_py), "--config=build.cxx-modules=false", "-o", str(out)],
                           capture_output=True, text=True, stdin=subprocess.DEVNULL)
        if r.returncode != 0:
            print(f"FAIL snakehead emit cpp --cxx-modules=off:\n{r.stdout}{r.stderr}")
            return 1
        files = {p.name: p.read_text(encoding="utf-8") for p in out.iterdir() if p.suffix in (".hpp", ".cpp")}
        depths = {s: deepest(files, s) for s in files if s.endswith(".cpp")}
        sources = sorted(depths)
        worst = max(sources, key=lambda s: depths[s])
        depth = depths[worst]
        ok = depth <= 1
        print(f"{'ok' if ok else 'FAIL'}: {len(sources)} sources, the deepest nesting of generated headers {depth} ({worst})")
        if args.cc:
            r = subprocess.run([str(args.snakehead), "run", "--native", str(main_py), "--config=build.cxx-modules=false", "--cc", args.cc,
                                "--build-dir", str(work / "build")], capture_output=True, text=True, stdin=subprocess.DEVNULL)
            built = r.returncode == 0 and r.stdout.strip() == str(args.n - 1)
            print(f"{'ok' if built else 'FAIL'}: snakehead run --cxx-modules=off --cc {args.cc}"
                  + ("" if built else f"\n{r.stdout[-2000:]}{r.stderr[-2000:]}"))
            ok = ok and built
            if compilers(args.cc) is not None:
                problems = standalone(args.snakehead, args.cc, work / "alone")
                for p in problems:
                    print(f"FAIL {p}")
                ok = ok and not problems
        return 0 if ok else 1
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
