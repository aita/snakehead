# SPDX-License-Identifier: MIT
"""The compiler translated from its OCaml to Python (compiler/ocaml/tools/python_of_ocaml) and compiled by Snakehead: the
`snakehead` that is distributed. Nothing it makes is in the repository.

    python tools/self_host.py                      # build/self-host/snakehead, by clang
    python tools/self_host.py --cc gcc
    python tools/self_host.py --translate          # the Python alone, in build/self-host/python
    python tools/self_host.py --translated         # from the Python that is there, without OCaml: with the compiler as it is built
    python tools/self_host.py --check              # and Snakehead's check of it

The steps: dune builds the OCaml compiler and the translator; the translator writes the Python (half a minute); the
OCaml compiler builds that, with the register VM in it. The last takes some 11 GB of memory and, on four processors, a quarter of an hour. Each step's seconds and the
sizes are printed and kept in OUT/times.json. docs/design/self-hosting-front.md says how it stands."""
from __future__ import annotations

import argparse
import json
import os
import platform
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOL = ROOT / "compiler" / "ocaml" / "tools" / "python_of_ocaml"
BUILT = ROOT / "_build" / "default" / "compiler" / "ocaml"
OCAML = BUILT / "src" / "cli" / "main.exe"
# The compiler's libraries (compiler/ocaml/src), all of them
LIBRARIES = ("syntax", "h1", "hir", "semantic", "opt", "cpp", "lower", "fmt", "hirjson", "host", "vm", "driver", "term", "cli")
# The Python that stands in place of a module: the system, the parser's tokens, what is kept between two programs
GIVEN = {"Host_unix": "host_unix.py", "Kept_same": "kept_same.py", "Tree_bytes": "tree_bytes.py", "Pygram": "pygram.py", "Workers": "workers.py"}
STACK = 1 << 30


def large_stack() -> None:
    """The compilers call themselves as deep as a program is nested, and this one's is large"""
    import resource
    _, most = resource.getrlimit(resource.RLIMIT_STACK)
    try:
        resource.setrlimit(resource.RLIMIT_STACK, (STACK if most == resource.RLIM_INFINITY else min(STACK, most), most))
    except (ValueError, OSError):   # (macOS allows 64 MB at most. OCaml's own stack does not go by it)
        pass


def run(command: list[str | Path], *, cwd: Path = ROOT, more: dict[str, str] | None = None, quiet: bool = False) -> None:
    env = {**os.environ, "SNAKEHEAD_STDLIB": str(ROOT / "stdlib"), **(more or {})}
    r = subprocess.run([str(c) for c in command], cwd=cwd, env=env, preexec_fn=None if os.name == "nt" else large_stack,   # (Windows: an executable's own says it)
                       stdout=subprocess.PIPE if quiet else None, check=False)
    if r.returncode != 0:
        if quiet:
            sys.stdout.buffer.write(r.stdout)
        sys.exit(f"{Path(str(command[0])).name} {' '.join(str(c) for c in command[1:3])} failed ({r.returncode})")


def translate(out: Path) -> None:
    """The whole compiler as Python in `out`, with its entry snakehead.py"""
    runtime = TOOL / "runtime"
    shutil.rmtree(out, ignore_errors=True)
    out.mkdir(parents=True)
    given = [a for module, file in GIVEN.items() for a in ("--given", f"{module}={runtime / file}")]
    parser = f"syntax/polypact_pygram.py={ROOT / 'compiler' / 'python' / 'syntax' / 'pygram.py'}+{runtime / 'pygram_loop.py'}"
    places = [a for lib in LIBRARIES for objects in sorted((BUILT / "src" / lib).glob(".*objs/byte")) for a in ("-I", f"{lib}={objects}")]
    run([BUILT / "tools" / "python_of_ocaml" / "src" / "main.exe", *given, "--copy", parser, *places, "--runtime", runtime / "ocaml_rt.py", "-o", out, "all"])
    for file in (runtime / "snakehead.py", runtime / "snakehead.toml", *(runtime / "host").glob("snk_os.*")):
        shutil.copy(file, out)
    run([OCAML, "stubgen", "snk_os.stubgen.py"], cwd=out, quiet=True)
    shutil.rmtree(out / "build", ignore_errors=True)   # (what it compiled for that)


def with_vm(cc: str, python: Path, out: Path) -> None:
    """The register VM (shvm) in the executable too, which starts itself as the VM by --as-vm (host/snk_os.cpp): compiled apart, its runtime in
    a namespace of its own"""
    kind, _, path = cc.partition("=")
    cxx = path or os.environ.get("CXX") or {"gcc": "g++"}.get(kind, "clang++")
    # (MIR's JIT, which a run asks for by SNAKEHEAD_VM_MIR: docs/design/mir-vm.md. Of the VMs that a release has, this one alone)
    mir = ["--mir", OCAML] if sys.platform == "linux" and platform.machine() == "x86_64" else []
    run([sys.executable, ROOT / "runtime" / "vm" / "build.py", "--embed", "--cxx", cxx, *mir, "-o", out], quiet=True)
    library = next(f for f in (out / "libshvm.a", out / "shvm.lib") if f.exists())   # (not by a pattern: shvm.lock is there too)
    # (in [host], the file's last table)
    text = (TOOL / "runtime" / "snakehead.toml").read_text(encoding="utf-8")
    (python / "snakehead.toml").write_text(f"{text}defines = [\"SNK_OS_WITH_VM\"]\nlibraries = [{json.dumps(library.as_posix())}]\n", encoding="utf-8", newline="\n")


def main() -> None:
    p = argparse.ArgumentParser(description=(__doc__ or "").split("\n", 1)[0])
    p.add_argument("--out", type=Path, default=ROOT / "build" / "self-host")
    p.add_argument("--cc", default="clang", help="clang, gcc, or either with =PATH")
    p.add_argument("--size", choices=("normal", "small"), default="normal")
    p.add_argument("--lto", action="store_true", help="link-time optimisation (clang): it needs more memory")
    p.add_argument("--int", dest="int_size", choices=("big", "64"), default="64", help="what an int of the translated Python is: 64, faster, is enough for OCaml's")
    p.add_argument("--gc", choices=("incremental", "generational"), default="generational", help="the collector of the translated compiler (docs/memory.md)")
    p.add_argument("--no-vm", action="store_true", help="without the register VM in the executable: run, test and repl build one apart")
    p.add_argument("--translate", action="store_true", help="only the Python")
    p.add_argument("--translated", type=Path, nargs="?", const=ROOT / "build" / "self-host" / "python", metavar="DIR", help="build what --translate wrote, into DIR")
    p.add_argument("--check", action="store_true", help="the Python, and Snakehead's check of it")
    p.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 1)
    o = p.parse_args()
    out: Path = o.out.resolve()
    seconds: dict[str, float] = {}

    def step(name: str, f: object) -> None:
        assert callable(f)
        start = time.monotonic()
        print(f"-- {name}", flush=True)
        f()
        seconds[name] = round(time.monotonic() - start, 1)

    program = (o.translated.resolve() if o.translated else out / "python") / "snakehead.py"
    if o.translated and not program.is_file():
        sys.exit(f"{program} is not there: --translate writes it")
    if not o.translated:
        step("the OCaml compiler", lambda: run(["dune", "build", "./compiler/ocaml/src/cli/main.exe", "./compiler/ocaml/tools"]))
        step("translate", lambda: translate(program.parent))
    if o.check:
        step("check", lambda: run([OCAML, "check", '--config=lints.cpython-may-diff="off"', "-X", "no-ast-compare", program]))
    if o.translate or o.check:
        return
    # (each method compiled once, in its module: the build without link-time optimisation would write it in every one)
    # (the seed of its hashes is fixed: SNAKEHEAD_HASH_SEED, a wrong one too, is for the program that it runs, whose VM reads it)
    compiled = ["--config=build.hash-seed=0", "--cc", o.cc, "--release", '--config=profile.release.debug="none"', "--config=profile.release.separate-methods=true",
                f"--config=profile.release.opt-level={3 if o.size == 'normal' else repr('s')}", f"--config=build.int={o.int_size if str(o.int_size).isdigit() else repr(o.int_size)}", f"--config=build.gc={o.gc!r}", "-j", str(o.jobs)]
    if not o.no_vm:
        step("the VM", lambda: with_vm(o.cc, program.parent, out / "vm"))
    step("build", lambda: run([OCAML, "build", program, *compiled, "--build-dir", out / "build"], more={} if o.lto else {"SNAKEHEAD_LTO": "0"}))
    # (the newest that the build wrote: DIR/<toolchain>-<profile>/)
    made = max((f for f in (out / "build").glob("*/snakehead*") if f.suffix in ("", ".exe")), key=lambda f: f.stat().st_mtime)
    final = out / ("snakehead.exe" if os.name == "nt" else "snakehead")
    shutil.copy(made, final)
    sizes = {"as built": made.stat().st_size}
    if os.name != "nt" and shutil.which("strip"):
        run(["strip", final])
    sizes["distributed"] = final.stat().st_size
    (out / "times.json").write_text(json.dumps({"seconds": seconds, "bytes": sizes}, indent=1) + "\n", encoding="utf-8")
    print("\n".join([f"{n}: {s} s" for n, s in seconds.items()] + [f"{n}: {b / 1e6:.1f} MB" for n, b in sizes.items()]))
    print(final)


if __name__ == "__main__":
    main()
