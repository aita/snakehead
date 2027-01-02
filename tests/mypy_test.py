# SPDX-License-Identifier: MIT
"""mypy --strict over the support package, the standard modules Snakehead ships (stdlib/), the
corpus, the test programs (cases, modules, cycles, expect, escapes, ranges, ffi) and the host tests (specification 8,
3.1: every program Snakehead accepts passes mypy --strict).

    python tests/mypy_test.py [FILE ...]

With files, only the groups that hold one of them (of the corpus and tests/cases, those files alone).
In a host test directory, script files are checked against the host API stubs
(`host.pyi` wins over `host.py`, as it does for any mypy user), and each CPython
twin of a stub (`host.py`) is checked on its own.
"""
from __future__ import annotations

import argparse
import contextlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "runtime" / "vm"))

import system  # noqa: E402 (runtime/vm/system.py: it reads the cdef)


def mypy(files: list[Path], cwd: Path, extra_path: list[Path]) -> tuple[bool, str]:
    env = dict(os.environ)
    env["MYPYPATH"] = os.pathsep.join(str(p) for p in [ROOT / "cpython-compat", *extra_path])
    r = subprocess.run([sys.executable, "-m", "mypy", "--config-file", str(ROOT / "mypy.ini"), "--strict", "--no-incremental",
                        *[str(f.relative_to(cwd)) for f in files]],
                       cwd=cwd, env=env, capture_output=True, text=True)
    return r.returncode == 0, r.stdout.strip()


def is_dynamic(path: Path) -> bool:
    """A module of dynamic code: the marker line among its first lines, as the compiler reads it."""
    head = path.read_text(encoding="utf-8").splitlines()[:10]
    return any(line.strip() == "# snakehead: mode=python" for line in head)


def system_stub() -> str:
    """mypy's view of snakehead_system, the C functions of the system that stdlib/ calls."""
    cdef, _ = system.read(ROOT / "stdlib" / "snakehead_system_build.py")
    lines = ["from typing import Any", "from _ffi_types import FFI", "", "class _Lib:"]
    for ret, name, params in system.functions(cdef):
        types = ["bytes" if "char" in p else "Any" if "*" in p else "int" for p in params]
        given = "".join(f", a{i}: {t}" for i, t in enumerate(types)) + (", /" if types else "")
        result = "None" if ret == "void" else "Any" if "*" in ret else "int"
        lines.append(f"    def {name}(self{given}) -> {result}: ...")
    return "\n".join([*lines, "", "lib: _Lib", "ffi = FFI", ""])


# hasattr() of a module, whose branch that never runs uses what is not there; a class without hints in a program that has them; a
# program without hints and without the marker, on purpose (and those named infer_*); int literals that a later use makes floats, which
# mypy takes as ints at once (docs/types.md, "An int literal without a hint")
NOT_MYPYS = {"int_literals_as_floats", "hasattr_module_branches", "value_classes", "deepcopy_by_name", "with_no_hints"}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("files", nargs="*", type=Path, help="only what holds these files")
    given = {f.resolve() for f in ap.parse_args().files}
    groups: list[tuple[str, list[Path], Path, list[Path]]] = [
        ("cpython-compat/snakehead", [ROOT / "cpython-compat" / "snakehead" / "__init__.py", ROOT / "cpython-compat" / "snakehead" / "types.py", ROOT / "cpython-compat" / "snakehead" / "runtime.py", ROOT / "cpython-compat" / "snakehead" / "pragma.py", ROOT / "cpython-compat" / "snakehead" / "reflect.py",
                                      ROOT / "cpython-compat" / "snakehead" / "futures.py",
                                      ROOT / "cpython-compat" / "snakehead" / "_futures.py",
                                      ROOT / "cpython-compat" / "snakehead" / "_startup.py",
                                      ROOT / "cpython-compat" / "snakehead" / "stubs.py"], ROOT, []),
        ("corpus", sorted(p for p in (ROOT / "tests" / "corpus").glob("*.py") if not is_dynamic(p)), ROOT, []),
        # not the modules of dynamic code (`# snakehead: mode=python`, SPEC.md 3.2): their unannotated
        # names are Any on purpose, which --strict rejects; the compiler and the corpus check them
        ("tests/cases", sorted(p for p in (ROOT / "tests" / "cases").glob("*.py") if not is_dynamic(p) and p.stem not in NOT_MYPYS and not p.stem.startswith("infer_")), ROOT, []),
    ]
    # programs of several modules, each from its own directory (where CPython finds its modules)
    # (tests/modules/shelf also finds modules in tests/modules/shared, as its snakehead.toml says)
    search_paths = {"shelf": [ROOT / "tests" / "modules" / "shared"]}
    for d in sorted(p for p in (ROOT / "tests" / "modules").iterdir() if p.is_dir()):
        if d.name in ("shadow", "shadow_math"):
            continue   # a module beside the program shadows (or would shadow) the standard one on
                       # purpose; mypy resolves files named like typing/random/math/sys there, so
                       # these programs are checked by the compiler and the corpus, not here
        if any(is_dynamic(p) for p in d.rglob("*.py")) or any(re.search(r"(?m)^mode = \"python\"", p.read_text()) for p in d.rglob("snakehead.toml")):
            continue   # (the modules of dynamic code, as above, and what calls their functions)
        if d.name in ("madelater", "uncalled", "hasnames", "hastypes", "importraise"):
            continue   # without hints, for inference across modules (infer_test.py checks what it writes); names bound on some paths only; a name imported in either of two ways
        groups.append((d.relative_to(ROOT).as_posix(), sorted(d.rglob("*.py")), d, search_paths.get(d.name, [])))
    # import cycles, each from its own directory too (not the one without hints, which
    # cycles_test.py checks the inferred hints of)
    for d in sorted(p for p in (ROOT / "tests" / "cycles").iterdir() if p.is_dir() and not (p / "inferred.txt").exists()):
        if all(is_dynamic(p) for p in d.rglob("*.py")):
            continue
        if d.name == "copiedbox":
            continue   # its two modules of dynamic code have no hints, and the program calls what is in them
        groups.append((d.relative_to(ROOT).as_posix(), sorted(d.rglob("*.py")), d, []))
    groups.append(("tests/cache/farm", sorted((ROOT / "tests" / "cache" / "farm").glob("*.py")), ROOT / "tests" / "cache" / "farm", []))
    groups.append(("tests/escapes", sorted((ROOT / "tests" / "escapes").glob("*.py")), ROOT / "tests" / "escapes", []))
    groups.append(("tests/relations", sorted((ROOT / "tests" / "relations").glob("*.py")), ROOT / "tests" / "relations", []))
    groups.append(("tests/ranges", sorted((ROOT / "tests" / "ranges").glob("*.py")), ROOT / "tests" / "ranges", []))
    # snakehead.ffi's programs, against stubs of the modules cffi generates (tests/ffi/stubs;
    # the build files are CPython's, read by the compiler, not programs)
    ffi_dir = ROOT / "tests" / "ffi"
    groups.append(("tests/ffi", sorted(p for p in ffi_dir.glob("*.py") if not p.name.endswith("_build.py")), ffi_dir, [ffi_dir / "stubs"]))
    # and one written without hints, with those inference writes
    groups.append(("tests/ffi/untyped", [ffi_dir / "untyped" / "annotated.py"], ffi_dir / "untyped", [ffi_dir / "stubs"]))
    # the programs that must stop with a fault: valid programs too, each from its own directory,
    # against the stubs their NAME.stubgen.py files write (which may be another test's)
    for d in sorted(p for p in (ROOT / "tests" / "expect").iterdir() if p.is_dir()):
        stubs = [(d / m.group(1)).resolve().parent for s in d.glob("*.stubgen.py")
                 for m in [re.search(r'output="([^"]+)"', s.read_text(encoding="utf-8"))] if m]
        groups.append((d.relative_to(ROOT).as_posix(), [p for p in sorted(d.glob("*.py")) if p.name not in ("vars_unordered.py", "vars_set_later.py", "class_attributes_refused.py", "function_class_twice.py")], d, [d, *stubs]))   # (without hints)
    for d in sorted(p for p in (ROOT / "tests" / "hosts").iterdir() if p.is_dir()):
        twins = {p.with_suffix(".py") for p in d.glob("*.pyi")}
        scripts = [p for p in sorted(d.glob("*.py")) if p not in twins]
        groups.append((f"{d.relative_to(ROOT).as_posix()} (script)", scripts, d, [d]))
        for t in sorted(twins):
            if t.exists():
                groups.append((f"{t.relative_to(ROOT).as_posix()} (CPython twin)", [t], d, []))
    if given:
        groups = [(name, [f for f in files if f in given] if name in ("corpus", "tests/cases") else files, cwd, path) for name, files, cwd, path in groups
                  if given & set(files) or (name not in ("corpus", "tests/cases") and cwd != ROOT and any(g.is_relative_to(cwd) for g in given))]
    failed = 0
    with ThreadPoolExecutor(max_workers=min(4, os.cpu_count() or 1)) as pool:
        results = list(pool.map(lambda g: mypy(g[1], g[2], g[3]), groups))
    for (name, _, _, _), (ok, out) in zip(groups, results):
        print(f"{'ok  ' if ok else 'FAIL'} {name}")
        if not ok:
            failed += 1
            print("    " + out.replace("\n", "\n    "))
    # the standard modules Snakehead ships, as a package of their own: mypy refuses a top-level
    # module named like one of CPython's it needs itself (abc), and from stdlib/ CPython would
    # import them in place of its own; an import of one another is checked against CPython's
    stdlib = not given or any(g.is_relative_to(ROOT / "stdlib") for g in given)
    with tempfile.TemporaryDirectory() if stdlib else contextlib.nullcontext("") as tmp:
        if not stdlib:
            print(f"{len(groups) - failed} of {len(groups)} groups clean")
            return 1 if failed else 0
        pkg = Path(tmp) / "snakehead_stdlib"
        shutil.copytree(ROOT / "stdlib", pkg)
        (pkg / "__init__.py").write_text("", encoding="utf-8")
        # (their cffi build file is CPython's to run; its module, a stub made of its cdef)
        (pkg / "snakehead_system_build.py").unlink()
        stubs = Path(tmp) / "stubs"
        stubs.mkdir()
        shutil.copy(ROOT / "tests" / "ffi" / "stubs" / "_ffi_types.pyi", stubs)
        (stubs / "snakehead_system.pyi").write_text(system_stub(), encoding="utf-8")
        # (the modules of its own that no CPython has, which the others import by name)
        for p in pkg.glob("snakehead_*.py"):
            shutil.move(p, stubs)
        # (gzip, SocketIO and their kin, over private names of io and zlib here: each checked against the others, not CPython's)
        own = Path(tmp) / "own"
        shutil.copytree(stubs, own)
        (stubs / "snakehead_sockets.py").unlink()
        for name in ("io.py", "zlib.py"):
            shutil.copy(pkg / name, own)
        for name in ("bz2.py", "gzip.py", "lzma.py", "_bz2.py", "_gzip.py", "_lzma.py", "_zstd.py", "compression"):
            shutil.move(pkg / name, own)
            if (pkg / "nofiles" / name).exists():
                (own / "nofiles").mkdir(exist_ok=True)
                shutil.move(pkg / "nofiles" / name, own / "nofiles")
        (own / "nofiles" / "__init__.py").write_text("", encoding="utf-8")
        ok, out = mypy(sorted(p for p in own.rglob("*.py") if not is_dynamic(p)), own, [own])
        print(f"{'ok  ' if ok else 'FAIL'} stdlib's files of compressed data and of sockets")
        if not ok:
            failed += 1
            print("    " + out.replace("\n", "\n    "))
        ok, out = mypy(sorted(p for p in stubs.glob("*.py") if not is_dynamic(p)) + sorted(p for p in pkg.rglob("*.py") if (p.name != "__init__.py" or p.parent != pkg) and not is_dynamic(p)),
                       Path(tmp), [stubs])
        print(f"{'ok  ' if ok else 'FAIL'} stdlib")
        if not ok:
            failed += 1
            print("    " + out.replace("\n", "\n    "))
    print(f"{len(groups) + 2 - failed} of {len(groups) + 2} groups clean")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
