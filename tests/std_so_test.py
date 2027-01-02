# SPDX-License-Identifier: MIT
"""The standard modules that the register VM has compiled to C++ (docs/design/stdlib-so.md) against their own bytecode and CPython.

    python tests/std_so_test.py [NAME...] [--snakehead EXE] [--shard K/N] [-j N]

Each program of corpus_test and of tests/vm/cases whose image calls that library is compiled twice, once so and once with the modules' bytecode
(SNAKEHEAD_VM_STD=image and =0), and both are run: the output, the exit status and what they say on stderr, tracebacks among it, must be the
same to the byte, and the output CPython's. (A program that vm_test knows to differ from CPython differs in both alike.) Of what no program there does:

- tests/std_so/*.py, so too: errors in documents and patterns, depth, great values.
- The sources: an image is not run with a library that was made of others (shvm says which module), and `snakehead run` takes the bytecode then.
- What is carried to another machine: an image of `build --vm` and a bundle have all of their bytecode; and a VM behind a link.
- An interrupt while the library runs ends the program as it does without it.

The other tests of standard modules run on the library with SNAKEHEAD_VM_STD=image in the environment: re_test.py --vm, cpython_lib_test.py.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import shard
from corpus_test import KNOWN_STDOUT, PROGRAMS, SEARCH_PATHS, needs_python, program_env, python_command
from oracle import require_oracle
from vm_test import CORPUS_KNOWN

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
MARK = b"std:"
FOREVER = 'import re\nprint("go", flush=True)\nre.match(r"(a*)*b", "a" * 60)\n'

Program = tuple[str, str, str, list[str]]


def programs() -> list[Program]:
    """corpus_test's (name, the file CPython runs, the file compiled, arguments) and those of a file each."""
    own: list[Program] = [("std_so/" + p.stem, str(p.relative_to(ROOT)), str(p.relative_to(ROOT)), []) for p in sorted((ROOT / "tests" / "std_so").glob("*.py"))]
    vm: list[Program] = [("vm/" + p.stem, str(p.relative_to(ROOT)), str(p.relative_to(ROOT)), []) for p in sorted((ROOT / "tests" / "vm" / "cases").glob("*.py"))]
    return own + vm + [p for p in PROGRAMS if "/hosts/" not in p[2]]


def shvm_of(exe: Path, image: bytes) -> Path:
    """The VM that has the C libraries that the image calls: the one that `snakehead run` builds."""
    libraries = sorted({m[1].decode() for m in re.finditer(rb"\b(zlib|sqlite3|bz2|lzma|zstd|hashlib|socket|ssl):\w", image)})
    if not libraries:
        return ROOT / "build" / "vm" / "shvm"
    from native_vm import shvm_with
    return shvm_with(exe, *libraries)


def compare(exe: Path, program: Program, out: Path) -> tuple[bool, str | None]:
    """Whether the program calls the library, and what is wrong."""
    name, py_file, build, args = program
    src = ROOT / build
    wanted = needs_python(py_file)
    if wanted is not None and sys.version_info[:2] < wanted:
        return False, None
    env = {**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat"), "PYTHONHASHSEED": "0", "SNAKEHEAD_HASH_SEED": "0", **program_env(build)}
    ran = []
    (src.parent / "build").mkdir(exist_ok=True)   # (where some write)
    for how in ("image", "0"):
        image = out / f"{name.replace('/', '_')}_{how}" / (src.stem + ".shbc")
        image.parent.mkdir(exist_ok=True)
        c = subprocess.run([str(exe), "build", "--vm", src.name, "-o", str(image)], capture_output=True, text=True, timeout=300, cwd=src.parent, env={**os.environ, "SNAKEHEAD_VM_STD": how})
        if how == "image" and name.startswith("std_so/") and (c.returncode != 0 or MARK not in image.read_bytes()):
            return True, f"it is there for the library, and does not call it: {c.stderr[-600:]}"
        if how == "image" and (c.returncode != 0 or MARK not in image.read_bytes()):
            return False, None
        if c.returncode != 0:
            return True, f"does not compile without the library: {c.stderr[-400:]}"
        try:
            r = subprocess.run([str(shvm_of(exe, image.read_bytes())), str(image), *args], capture_output=True, timeout=180, cwd=src.parent, env=env)
        except subprocess.TimeoutExpired:
            return True, f"SNAKEHEAD_VM_STD={how}: no end in 180 s"
        ran.append((r.returncode, r.stdout, r.stderr.replace(str(image.parent).encode(), b"DIR")))
    if ran[0] != ran[1]:
        part = next(i for i in range(3) if ran[0][i] != ran[1][i])
        return True, f"another {('exit status', 'output', 'stderr')[part]}: with the library {ran[0][part]!r:.600}, with bytecode {ran[1][part]!r:.600}"
    if name in CORPUS_KNOWN or name in KNOWN_STDOUT:
        return True, None
    cmd, cwd, _ = python_command(py_file)
    env["PYTHONPATH"] = os.pathsep.join([env["PYTHONPATH"], *(str(ROOT / d) for d in SEARCH_PATHS.get(name, []))])
    py = subprocess.run([*cmd, *args], capture_output=True, cwd=cwd, env=env, timeout=300)
    if (py.returncode, py.stdout) != ran[0][:2]:
        return True, f"CPython: exit status {py.returncode}, output {py.stdout!r:.600}; here {ran[0][0]}, {ran[0][1]!r:.600}"
    return True, None


def other_sources(exe: Path, out: Path) -> list[str]:
    """An image and a library of different sources."""
    failed = []
    program = out / "sources.py"
    program.write_text('import re\nprint(re.sub("b+", "x", "abbc"))\n')
    image = out / "sources.shbc"
    env = {**os.environ, "SNAKEHEAD_VM_STD": "image"}
    subprocess.run([str(exe), "build", "--vm", str(program), "-o", str(image)], env=env, check=True, capture_output=True)
    library = (ROOT / "build" / "vm" / "libsnakehead_std.so").resolve()
    data = library.read_bytes()
    at = data.index(b"re._engine ", data.index(b"snakehead-std-sources")) + len(b"re._engine ")
    other = out / "libsnakehead_std.so"
    other.write_bytes(data[:at] + b"00000000" + data[at + 8:])
    shvm = str(ROOT / "build" / "vm" / "shvm")
    if (r := subprocess.run([shvm, "--std", str(library), str(image)], capture_output=True, text=True)).stdout != "axc\n":
        failed.append(f"--std: {r}")
    r = subprocess.run([shvm, "--std", str(other), str(image)], capture_output=True, text=True)
    if r.returncode == 0 or r.stdout or "another source of re._engine" not in r.stderr:
        failed.append(f"a library of other sources is taken: {r}")
    # (`snakehead run` looks at the library first: one of other sources in the cache, and it takes the bytecode)
    cached = library.with_name("kept.so")
    library.rename(cached)
    try:
        library.write_bytes(other.read_bytes())
        r = subprocess.run([str(exe), "run", str(program), "--build-dir", str(out)], capture_output=True, text=True, env={**os.environ, "SNAKEHEAD_VM_STD": "", "SNAKEHEAD_LOAD_LOG": "1"})
    finally:
        cached.replace(library)
    if r.stdout != "axc\n" or "bytecode is used" not in r.stderr:
        failed.append(f"run with a library of other sources: {r}")
    return failed


def carried(exe: Path, out: Path) -> list[str]:
    """What goes to another machine: an image of `build --vm` has all of its bytecode, and runs on a VM with no library beside it. One that calls
    the library (`run`'s own) is an error there. A VM that is given is found through a link, and its library beside the file itself."""
    failed = []
    program = out / "carried.py"
    program.write_text('import re\nprint(re.sub("b+", "x", "abbc"))\n')
    shvm = ROOT / "build" / "vm" / "shvm"
    alone, links = out / "alone", out / "links"
    alone.mkdir()
    links.mkdir()
    shutil.copy(shvm, alone / "shvm")
    env = {k: v for k, v in os.environ.items() if k != "SNAKEHEAD_VM_STD"}
    for how, given in (("plain", env), ("calls", env | {"SNAKEHEAD_VM_STD": "image"})):
        image = out / f"{how}.shbc"
        subprocess.run([str(exe), "build", "--vm", str(program), "-o", str(image)], env=given, check=True, capture_output=True)
        r = subprocess.run([str(alone / "shvm"), str(image)], capture_output=True, text=True)
        if (MARK in image.read_bytes()) != (how == "calls") or ((r.returncode, r.stdout) != (0, "axc\n") if how == "plain" else r.returncode == 0 or r.stdout != "" or "libsnakehead_std.so" not in r.stderr):
            failed.append(f"the image {how} on a VM alone: {r}")
    bundle = subprocess.run([str(exe), "build", "--vm", "--standalone", f'--config=vm.path={json.dumps(str(shvm))}', str(program), "-o", str(alone / "app")], env=env, capture_output=True, text=True)
    r = subprocess.run([str(alone / "app")], capture_output=True, text=True) if bundle.returncode == 0 else bundle
    if (r.returncode, r.stdout) != (0, "axc\n"):
        failed.append(f"a bundle: {r}")
    (links / "shvm").symlink_to(alone / "shvm")
    log = env | {"SNAKEHEAD_SHVM": str(links / "shvm"), "SNAKEHEAD_LOAD_LOG": "1"}
    run = [str(exe), "run", str(program), "--build-dir", str(out / "linked")]
    for there, said in ((False, "bytecode is used"), (True, f"library is used: {alone.resolve() / 'libsnakehead_std.so'}")):
        if there:
            shutil.copy((shvm.parent / "libsnakehead_std.so").resolve(), alone / "libsnakehead_std.so")
        r = subprocess.run(run, env=log, capture_output=True, text=True)
        if r.stdout != "axc\n" or said not in r.stderr:
            failed.append(f"a VM behind a link, its library {'there' if there else 'not there'}: {r}")
    return failed


def has_own_vm(exe: Path, out: Path) -> bool:
    """Whether the compiler has the VM in itself, as a release's has (tools/self_host.py)."""
    program = out / "own.py"
    program.write_text("print(1)\n")
    subprocess.run([str(exe), "build", "--vm", str(program), "-o", str(out / "own.shbc")], check=True, capture_output=True)
    r = subprocess.run([str(exe), "--as-vm", str(out / "own.shbc")], capture_output=True, text=True)
    return (r.returncode, r.stdout) == (0, "1\n")


def without(exe: Path, out: Path) -> list[str]:
    """Such a compiler's VM has a runtime of other names, for which there is no library: no image calls one, whatever is asked for, and the programs
    that are there for the library print CPython's output."""
    failed = []
    for p in sorted((ROOT / "tests" / "std_so").glob("*.py")):
        image = out / (p.stem + ".shbc")
        env = {**os.environ, "SNAKEHEAD_VM_STD": "image", "PYTHONPATH": str(ROOT / "cpython-compat")}
        subprocess.run([str(exe), "build", "--vm", str(p), "-o", str(image)], env=env, check=True, capture_output=True)
        ran = subprocess.run([str(exe), "run", str(p), "--build-dir", str(out / p.stem)], env=env, capture_output=True, text=True)
        cpython = subprocess.run([sys.executable, str(p)], env=env, capture_output=True, text=True)
        if MARK in image.read_bytes() or (ran.returncode, ran.stdout) != (cpython.returncode, cpython.stdout):
            failed.append(f"{p.stem}, without the library: {ran}")
    return failed


def interrupted(exe: Path, out: Path) -> list[str]:
    program = out / "forever.py"
    program.write_text(FOREVER)
    said = []
    for how in ("", "0"):
        p = subprocess.Popen([str(exe), "run", program.name, "--build-dir", str(out / f"int{how}")], cwd=out, env={**os.environ, "SNAKEHEAD_VM_STD": how}, stdout=subprocess.PIPE,
                             stderr=subprocess.PIPE, start_new_session=True)
        assert p.stdout is not None
        p.stdout.readline()
        time.sleep(0.3)
        os.killpg(p.pid, signal.SIGINT)
        try:
            _, err = p.communicate(timeout=20)
        except subprocess.TimeoutExpired:
            os.killpg(p.pid, signal.SIGKILL)
            return [f"an interrupt does not end the program (SNAKEHEAD_VM_STD={how!r})"]
        said.append((p.returncode, err))
    return [] if said[0] == said[1] and b"KeyboardInterrupt" in said[0][1] else [f"interrupted: {said}"]


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("names", nargs="*", metavar="NAME", help="the programs whose name has one of these in it (default: all)")
    ap.add_argument("--snakehead", type=Path, default=SNAKEHEAD)
    ap.add_argument("-j", type=int, default=os.cpu_count() or 2)
    shard.add_option(ap)
    a = ap.parse_args()
    require_oracle("tests/std_so_test.py")
    exe = a.snakehead.resolve()
    chosen = a.shard.of([p for p in programs() if not a.names or any(n in p[0] for n in a.names)])
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp)
        if has_own_vm(exe, out):
            failed = without(exe, out) + interrupted(exe, out)
            print("\n".join([*(f"FAIL {f}" for f in failed), f"std_so_test: this compiler has the VM in itself and takes the modules' bytecode, {len(failed)} failed"]))
            return 1 if failed else 0
        failed = [] if a.names or a.shard.k != 1 else other_sources(exe, out) + carried(exe, out) + interrupted(exe, out)
        for f in failed:
            print("FAIL", f)
        used = 0
        with ThreadPoolExecutor(a.j) as pool:
            for p, (uses, wrong) in zip(chosen, pool.map(lambda p: compare(exe, p, out), chosen)):
                used += uses
                if wrong is not None:
                    failed.append(p[0])
                    print(f"FAIL {p[0]}: {wrong}", flush=True)
    print(f"std_so_test: {used} of {len(chosen)} programs call the library, {len(failed)} failed")
    return 1 if failed or used == 0 else 0


if __name__ == "__main__":
    sys.exit(main())
