# SPDX-License-Identifier: MIT
"""The forms of `snakehead build` (docs/design/build-kinds.md): the same programs in each.

    python tests/build_kinds_test.py [--kind native] [--kind bytecode] [--kind bundle] [--kind wasm] [--snakehead EXE] [--shvm EXE]
                                    [--vm-cases] [--pack]

Each program of PROGRAMS is built in each kind and run with arguments: its stdout, its exit status
and its uncaught exception's report must be CPython's. Then the errors: what a kind cannot take is an
error of the build, at the import that needs more, before any file is written; the option's own
errors; the forms in snakehead.toml; -o; the notices beside each form. A bundle whose file is cut,
stripped or changed says so and runs nothing. A bundle for macOS is not run: its file's structure is
checked, of a small Mach-O executable that clang and ld64.lld make here (skipped without them).

wasm needs Emscripten and node, and is tested only where --kind wasm asks for it.

--vm-cases: also some of tests/vm/cases as bytecode, for a system where the whole vm_test is not run.
--pack: tests/pack_test.py after it, with the same shvm.

shvm is built first (runtime/vm/build.py --ship, into build/vm-kinds) unless --shvm names one, or no kind needs it.
"""
from __future__ import annotations

import argparse
import os
import shutil
import struct
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
KINDS = ("native", "bytecode", "bundle", "wasm")
DEFAULT = KINDS[:3]
ON_VM = ("bytecode", "bundle")
# the options of each
FORM = {"native": ["--native"], "bytecode": ["--vm"], "bundle": ["--vm", "--standalone"], "wasm": ["--target=wasm"]}

# (the program, its arguments)
PROGRAMS: list[tuple[str, list[str]]] = [("tests/cases/closures.py", []), ("tests/cases/formatting.py", []), ("tests/cases/notices.py", []),
            ("tests/corpus/paths.py", []), ("tests/modules/zoo/zoo.py", []), ("tests/modules/samenames/samenames.py", [])]

# (tests/vm/cases, of --vm-cases: what a system or its C library can make different)
VM_CASES = ("basics", "classes", "containers", "errors", "fixed_width", "generator_gc", "generators", "int_big",
            "dynamic_basics", "dynamic_exception_values", "dynamic_format_numbers", "dynamic_hash_first", "dynamic_numbers", "dynamic_oserror")

# sys.argv, the exit status, a report of several frames; in a directory with a space and letters that are not ASCII
OWN = {
    "argv.py": ("import sys\n\nprint(len(sys.argv), sys.argv[1:])\nsys.exit(len(sys.argv))\n",
                ["a b", "", "\xe9t\xe9", "\u65e5\u672c", "--repl", "-c", "*"]),
    "raises.py": ("def inner(n: int) -> int:\n    return 10 // n\n\n\ndef outer(n: int) -> int:\n    return inner(n) + 1\n\n\n"
                  'print("before")\nprint(outer(0))\n', []),
    "files.py": ('import os\n\nwith open("files.tmp", "w", encoding="utf-8") as f:\n    f.write("written\\n")\n'
                 'with open("files.tmp", encoding="utf-8") as g:\n    print(g.read(), end="")\nos.remove("files.tmp")\n'
                 'print(os.path.exists("files.tmp"))\nopen("files.tmp")\n', []),
    "message.py": ('import sys\n\nprint("out")\nsys.exit("to stderr")\n', []),
}
# Live data past 1 GiB, in small objects, in one object and in a list's items
MEMORY = """class Node:
    def __init__(self, i: int) -> None:
        self.i = i
        self.xs = [i]


nodes = [Node(i) for i in range(4_000_000)]
try:
    data = bytearray(600_000_000)
    print(len(data))
except MemoryError:
    print("MemoryError")
zeros = [0] * 100_000_000
print(len(nodes), nodes[-1].xs, len(zeros), sum(n.i for n in nodes))
"""
LIBRARIES = """import hashlib
import zlib

packed = zlib.compress(b"snake" * 100)
print(zlib.decompress(packed) == b"snake" * 100, hashlib.sha256(b"snake").hexdigest())
"""
PAUSES = """from snakehead.runtime import heap_info


class Node:
    def __init__(self, i: int) -> None:
        self.xs = [i] * 8


kept: list[Node] = []
for i in range(1_000_000):
    n = Node(i)
    if i % 500 == 0:
        kept.append(n)
print(len(kept), heap_info().collections > 0 and heap_info().longest_pause_us > 0)
"""
WARNS = "x: float = 1\nprint(x)\n"

ODD_DIRECTORY = "a dir \xe9 \u65e5"

# An executable for macOS with shvm's slot (runtime/vm/attached.hpp) and nothing else of it
MACHO = """__attribute__((aligned(16), used)) volatile unsigned char slot[128] = {
    'S', 'H', 'V', 'M', '-', 'S', 'L', 'O', 'T', '-', 0x91, 0xc3, 0x5e, 0xa8, 0x17, 0xf2, 1, 0, 0, 0, %d, 0, 0, 0};
int main(void) { return slot[24]; }
"""
SYSTEM_LIBRARY = """--- !tapi-tbd
tbd-version: 4
targets: [ arm64-macos ]
install-name: '/usr/lib/libSystem.B.dylib'
exports:
  - targets: [ arm64-macos ]
    symbols: [ dyld_stub_binder ]
...
"""

DATA_APP = """from pathlib import Path

from deep.loads import two

ROOT = Path(__file__).parent.parent
print((ROOT / "images" / "one.txt").read_text(encoding="utf-8"), (ROOT / "level.txt").read_text(encoding="utf-8"), two(), end="")
print(__file__)
"""
DATA_MODULE = """import os.path


def two() -> str:
    here = os.path.dirname(__file__)
    with open(os.path.join(here, "..", "..", "images", "more", "two \xe9.txt"), encoding="utf-8") as f:
        return f.read()
"""

THREADS = "import threading\n\n\ndef work() -> None:\n    print(1)\n\n\nt = threading.Thread(target=work)\nt.start()\nt.join()\n"


def run(cmd: list[str], **more: object) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", stdin=subprocess.DEVNULL, timeout=600, **more)  # type: ignore[call-overload,no-any-return]


def last_line(text: str) -> str:
    lines = [x for x in text.splitlines() if x.strip()]
    return lines[-1] if lines else ""


def frames(text: str) -> list[str]:
    """A report's frames: line and function (a native build names the file as it was given)."""
    return [x.split(", ", 1)[1] for x in text.splitlines() if x.startswith('  File "')]


class Test:
    def __init__(self, snakehead: Path, shvm: Path | None, kinds: list[str]) -> None:
        self.snakehead, self.shvm, self.kinds = snakehead, shvm or Path("no-shvm"), kinds
        self.env = dict(os.environ, SNAKEHEAD_SHVM=str(self.shvm), PYTHONUTF8="1", PYTHONHASHSEED="0", SNAKEHEAD_HASH_SEED="0")
        self.failures: list[str] = []

    def fail(self, what: str) -> None:
        self.failures.append(what)
        print(f"FAIL {what}", flush=True)

    def build(self, src: Path, out: Path, *options: str) -> subprocess.CompletedProcess[str]:
        return run([str(self.snakehead), "build", src.name, "--build-dir", str(out), *options], cwd=src.parent, env=self.env)

    def program(self, src: Path, args: list[str], out: Path, kinds: list[str] | None = None) -> None:
        """src in every kind, each run as its user would"""
        name = src.name
        kinds = kinds or self.kinds
        built = []
        for kind in kinds:
            b = self.build(src, out, *FORM[kind])
            if b.returncode != 0 or len(b.stdout.splitlines()) != 1:
                self.fail(f"{name}: the build as {kind}: exit status {b.returncode}, {b.stdout!r}\n{b.stderr[-2000:]}")
                return
            built.append(b.stdout.strip())
        py = run([sys.executable, name, *args], cwd=src.parent, env={**self.env, "PYTHONPATH": str(ROOT / "cpython-compat")})
        for kind, path in zip(kinds, built):
            cmd = {"bytecode": [str(self.shvm), path], "wasm": ["node", path]}.get(kind, [path])
            got = run([*cmd, *args], cwd=src.parent, env=self.env)
            wrong = []
            if got.stdout != py.stdout:
                wrong.append(f"stdout {got.stdout[-500:]!r}, CPython {py.stdout[-500:]!r}")
            if got.returncode != py.returncode:
                wrong.append(f"exit status {got.returncode}, CPython {py.returncode}")
            want = frames(py.stderr)
            # (the VM starts at the function that `if __name__ == "__main__":` calls: no frame of <module>)
            if kind in ON_VM and "__main__" in (src.read_text(encoding="utf-8")) and want and want[0].endswith("in <module>"):
                want = want[1:]
            if last_line(got.stderr) != last_line(py.stderr) or frames(got.stderr) != want:
                wrong.append(f"stderr {got.stderr!r}, CPython {py.stderr!r}")
            if kind == "wasm" and not Path(path).with_suffix(".wasm").is_file():
                wrong.append("no .wasm beside it")
            if not (Path(path).parent / "THIRD-PARTY-NOTICES.txt").is_file():
                wrong.append("no THIRD-PARTY-NOTICES.txt beside it")
            if wrong:
                self.fail(f"{name} as {kind}: " + "; ".join(wrong))
            else:
                print(f"ok   {name} as {kind}", flush=True)

    def refused(self, what: str, src: Path, options: list[str], error: str) -> None:
        """A build that ends with `error` and leaves no file"""
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "out"
            b = self.build(src, out, *options)
            left = [p for p in out.rglob("*") if p.is_file()] if out.exists() else []
            if b.returncode == 0 or last_line(b.stderr) != error or left:
                self.fail(f"{what}: exit status {b.returncode}, {last_line(b.stderr)!r}, not {error!r}; files left: {left}")
            else:
                print(f"ok   {what}", flush=True)

    def errors(self, tmp: Path) -> None:
        plain = tmp / "plain.py"
        plain.write_text('print("plain")\n', encoding="utf-8")
        self.refused("--shvm without a bundle", plain, ["--native", "--shvm", str(self.shvm)],
                     "snakehead: error: --shvm is the VM that --vm --standalone puts the program in")
        self.refused("a host's program", ROOT / "tests/hosts/counter/tally.py", ["--vm"],
                     "tally.py:2:1: error: import of counter: the VM has not the program's host: without --vm it is compiled to C++")
        self.refused("snakehead.ffi", ROOT / "tests/ffi/args.py", ["--vm"],
                     "args.py:7:1: error: import of _tiny: the VM has no snakehead.ffi: without --vm it is compiled to C++")
        self.refused("--cc wasm", plain, ["--cc", "wasm"], "snakehead: error: --cc names a C++ compiler for this machine: write --target=wasm for wasm")
        self.refused("--cc of an image", plain, ["--cc", "clang", "--vm"], "snakehead: error: --cc=clang is of a program compiled to C++: --vm compiles none")
        self.refused("--release of an image", plain, ["--release", "--vm"], "snakehead: error: --release is of a program compiled to C++: --vm compiles none")
        self.refused("--int=native of an image", plain, ["--int=native", "--vm"],
                     "snakehead: error: the register VM has Python's int only: --int 64, 32 or native (int in [build] of the project file) is of programs compiled to C++")
        self.refused("--vm for WebAssembly", plain, ["--vm", "--target=wasm"], "snakehead: error: --vm and --target=wasm: a program is an image for the VM, or compiled to C++")
        self.refused("--standalone without --vm", plain, ["--standalone"], "snakehead: error: --standalone is of the VM: write --vm --standalone. "
                     "A program compiled to C++ is one file already")
        self.refused("a library in one file with the VM", plain, ["--lib", "--vm", "--standalone"], "snakehead: error: --standalone: a library is loaded by a program, and is no program itself")
        self.refused("two files built to one", plain, ["--vm", "--standalone", "--pack=file,app", "-o", "one"], "snakehead: error: --pack=app needs name in [application] of snakehead.toml")

        self.refused("--gc of an image", plain, ["--gc", "incremental", "--vm"],
                     "snakehead: error: --gc is of the VM that runs the program, not of its image: --vm makes an image alone")
        self.refused("--gc with --shvm", plain, ["--gc", "incremental", "--vm", "--standalone", "--shvm", str(self.shvm)],
                     f"snakehead: error: --gc incremental: the VM is given, {self.shvm}, and has the collector that it was built with (runtime/vm/build.py --gc incremental builds one)")

    def collectors(self, tmp: Path) -> None:
        """--gc: the program on the VM with either collector, by option and by project file"""
        (tmp / "pauses.py").write_text(PAUSES, encoding="utf-8")
        env = {k: v for k, v in os.environ.items() if k != "SNAKEHEAD_SHVM"}

        def run(what: str, *options: str, ends: str = "2000 True") -> None:
            r = subprocess.run([str(self.snakehead), *options], cwd=tmp, env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True, encoding="utf-8", timeout=1200)
            got = last_line(r.stdout) if r.returncode == 0 else last_line(r.stderr)
            if got != ends:
                self.fail(f"--gc: {what}: {got!r}, not {ends!r}")
                print("\n".join((r.stdout + r.stderr).splitlines()[-40:]), flush=True)   # (the C++ compiler's own words)
            else:
                print(f"ok   --gc: {what}", flush=True)
        for gc in ("mini", "incremental", "default"):
            run(f"run, {gc}", "run", "pauses.py", "--gc", gc)
        run("run --vm, mini", "run", "--vm", "--gc", "mini", "pauses.py")
        (tmp / "mini.toml").write_text('[build]\ngc = "mini"\n', encoding="utf-8")
        (tmp / "board.toml").write_text('[vm]\npreset = "mcu"\n', encoding="utf-8")
        run("the project file's", "run", "--project", "mini.toml", "pauses.py")
        run("a board's VM", "run", "--project", "board.toml", "pauses.py", "--gc", "incremental",
            ends="snakehead: error: --gc incremental: the VM's profile is mcu, a board's, which has the mini collector: the incremental one needs more memory than a board has")
        run("a device", "repl", "--gc", "incremental", "--device", "none",
            ends="snakehead: error: --gc incremental: --device names a machine that has its VM already, a board's with the mini collector: the incremental one needs more memory than a board has")
        run("an unknown one", "run", "pauses.py", "--gc", "big", ends="  hint: snakehead run --help")
        run("one of compiled programs", "run", "pauses.py", "--gc", "generational",
            ends="snakehead: error: --gc generational is of a program compiled to C++: the VM has the collectors mini and incremental")
        run("the other one", "run", "pauses.py", "--gc", "moving",
            ends="snakehead: error: --gc moving is of a program compiled to C++: the VM has the collectors mini and incremental")

    def wasm(self, tmp: Path) -> None:
        """--target=wasm: what it refuses, `run`, and target = "wasm" in [build]"""
        there = tmp / "wasm"
        there.mkdir()
        (there / "threads.py").write_text(THREADS, encoding="utf-8")
        b = self.build(there / "threads.py", there / "out", "--target=wasm")
        want = "snakehead: error: import of threading: a WebAssembly build has no threads (its main thread cannot wait: SPEC.md 5.3)"
        if b.returncode == 0 or last_line(b.stderr) != want:
            self.fail(f"threading as wasm: exit status {b.returncode}, {last_line(b.stderr)!r}, not {want!r}")
        else:
            print("ok   threading as wasm", flush=True)
        app = there / "app.py"
        app.write_text('import sys\n\nprint("app", sys.argv[1:])\nsys.exit(3)\n', encoding="utf-8")
        (there / "snakehead.toml").write_text('[build]\ntarget = "wasm"\n', encoding="utf-8")
        b = self.build(app, there / "out")
        if b.returncode != 0 or not b.stdout.strip().endswith("app.js"):
            self.fail(f"target = \"wasm\": exit status {b.returncode}, {b.stdout!r}\n{b.stderr[-1000:]}")
        b = self.build(app, there / "out", "-o", str(there / "put") + "/")
        if b.returncode != 0 or run(["node", str(there / "put" / "app.js"), "x"], cwd=tmp, env=self.env).stdout != "app ['x']\n":
            self.fail(f"build -o DIR/ of WebAssembly: exit status {b.returncode}, {b.stdout!r}\n{b.stderr[-1000:]}")
        # (run is of the VM, whatever the project file says of the build)
        for what, options in (("run", []), ("run --target=wasm", ["--target=wasm"])):
            r = run([str(self.snakehead), "run", app.name, "--build-dir", str(there / "out"), *options, "--", "x", "y z"], cwd=there, env=self.env)
            if (r.returncode, r.stdout) != (3, "app ['x', 'y z']\n"):
                self.fail(f"{what}: exit status {r.returncode}, {r.stdout!r}\n{r.stderr[-1000:]}")
            else:
                print(f"ok   {what}", flush=True)

    def hosted(self, tmp: Path) -> None:
        """A bundle of a program that calls a host's C++ API: its VM is built with the host in it"""
        src = ROOT / "tests" / "hosts" / "counter" / "tally.py"
        b = self.build(src, tmp / "hosted", "--vm", "--standalone")
        r = run([b.stdout.strip().splitlines()[-1]]) if b.returncode == 0 else b
        # (it ends with an error that the host reports)
        if r.returncode != 1 or not r.stdout.startswith("total 285 81225\ntally!\n") or last_line(r.stderr) != "ZeroDivisionError: share of 0":
            self.fail(f"a bundle with a host: exit status {r.returncode}, {r.stdout[-500:]!r}\n{r.stderr[-1000:]}")
        else:
            print("ok   a bundle with a host", flush=True)

    def damaged(self, tmp: Path) -> None:
        """Bundles that are not as they were built, and what is no shvm"""
        src = tmp / "whole.py"
        src.write_text('print("whole")\n', encoding="utf-8")
        b = self.build(src, tmp / "damaged", "--vm", "--standalone")
        if b.returncode != 0:
            self.fail(f"a bundle: {b.stderr[-1000:]}")
            return
        built = Path(b.stdout.strip())
        data = built.read_bytes()

        def placed(name: str, content: bytes) -> Path:
            """A program of a name of its own: the system may refuse a write to one that has just run (Text file busy)."""
            image = built.parent / (name + built.suffix)
            image.write_bytes(content)
            image.chmod(0o755)
            return image

        begin = data.rfind(b"SHBC")
        for k, (what, changed, error) in enumerate((
                ("whole", data, ""),
                ("cut", data[:-3], "the program is damaged (its file is cut)"),
                ("without its image", data[:begin], "the program is damaged (its file is cut)"),
                ("changed", data[:-9] + bytes([data[-9] ^ 1]) + data[-8:], "the program is damaged (its bytecode is not what was built)"))):
            image = placed(f"bad{k}", changed)
            r = run([str(image), str(built.parent / "nothing.shbc")], env=self.env)
            want = (0, "whole\n", "") if not error else (2, "", f"{image}: {error}\n")
            if (r.returncode, r.stdout, r.stderr) != want:
                self.fail(f"a bundle {what}: {(r.returncode, r.stdout, r.stderr)}, not {want}")
            else:
                print(f"ok   a bundle {what}", flush=True)
        image = placed("attached", data)
        self.refused("a bundle as --shvm", src, ["--vm", "--standalone", "--shvm", str(image)],
                     f"snakehead: error: {image}: a program is attached to it already: a bundle is made from shvm itself")
        self.refused("another program as --shvm", src, ["--vm", "--standalone", "--shvm", sys.executable],
                     f"snakehead: error: {sys.executable}: not a shvm that a program can be attached to (runtime/vm/build.py --ship makes one)")
        slot = data.find(b"SHVM-SLOT-")
        old = bytearray(self.shvm.read_bytes())
        (version,) = struct.unpack_from("<I", old, slot + 20)
        struct.pack_into("<I", old, slot + 20, version - 1)
        image = placed("older", bytes(old))
        self.refused("a shvm of another image version", src, ["--vm", "--standalone", "--shvm", str(image)],
                     f"snakehead: error: {image}: it runs images of version {version - 1}, and this Snakehead makes version {version}")

    def macos(self, tmp: Path) -> None:
        """A bundle for macOS: its string table, the last part of __LINKEDIT, reaches the file's end over the
        image, and it has no signature (codesign adds one after both)"""
        linker = shutil.which("ld64.lld") or shutil.which("ld64.lld-18")
        if linker is None or shutil.which("clang") is None:
            print("skip a bundle for macOS (no clang or no ld64.lld)")
            return
        there = tmp / "macos"
        there.mkdir()
        (there / "app.py").write_text('print("app")\n', encoding="utf-8")
        shvm = self.shvm.read_bytes()
        (version,) = struct.unpack_from("<I", shvm, shvm.find(b"SHVM-SLOT-") + 20)
        (there / "vm.c").write_text(MACHO % version, encoding="utf-8")
        (there / "libSystem.tbd").write_text(SYSTEM_LIBRARY, encoding="utf-8")
        for cmd in (["clang", "--target=arm64-apple-macos11", "-c", "vm.c", "-o", "vm.o"],
                    [linker, "-arch", "arm64", "-platform_version", "macos", "11.0", "11.0", "-adhoc_codesign", "vm.o", "libSystem.tbd", "-o", "vm"]):
            r = run(cmd, cwd=there)
            if r.returncode != 0:
                self.fail(f"the executable for macOS: {r.stderr[-1000:]}")
                return
        b = self.build(there / "app.py", there / "out", "--vm", "--standalone", "--shvm", str(there / "vm"))
        app = there / "out" / "bundle-macos-aarch64" / "app"
        if b.returncode != 0 or not app.is_file():
            self.fail(f"a bundle for macOS: exit status {b.returncode}, {b.stderr[-1000:]}")
            return
        data = app.read_bytes()
        commands, at = {}, 32
        for _ in range(struct.unpack_from("<I", data, 16)[0]):
            kind, size = struct.unpack_from("<II", data, at)
            commands[data[at + 8:at + 18] if kind == 0x19 else kind] = at
            at += size
        offset, size = struct.unpack_from("<QQ", data, data.find(b"SHVM-SLOT-") + 24)
        strings, strings_size = struct.unpack_from("<II", data, commands[0x2] + 16)
        linkedit, linkedit_size = struct.unpack_from("<QQ", data, commands[b"__LINKEDIT"] + 40)
        found = {"the image": data[offset:offset + 4] == b"SHBC" and offset + size == len(data),
                 "the load commands' size": at - 32 == struct.unpack_from("<I", data, 20)[0],
                 "no signature": 0x1d not in commands,
                 "the string table's end": strings + strings_size == len(data),
                 "__LINKEDIT's end": linkedit + linkedit_size == len(data)}
        wrong = [what for what, right in found.items() if not right]
        if wrong:
            self.fail(f"a bundle for macOS: wrong: {', '.join(wrong)}")
        else:
            print("ok   a bundle for macOS (its structure; not run)", flush=True)

    def data(self, tmp: Path) -> None:
        """data in [application] and __file__: every kind built to be moved finds its files beside itself, in another
        directory and with the sources gone, and has no path of this machine in it; `run` and a dev build use the sources'"""
        there = tmp / "sources"
        files = {"src/app.py": DATA_APP, "src/deep/__init__.py": "", "src/deep/loads.py": DATA_MODULE, "images/one.txt": "one\n",
                 "images/more/two \xe9.txt": "two\n", "level.txt": "level\n",
                 "snakehead.toml": '[application]\nname = "Pictures"\ndata = ["images", "level.txt"]\n'}
        for name, text in files.items():
            (there / name).parent.mkdir(parents=True, exist_ok=True)
            (there / name).write_text(text, encoding="utf-8")
        app = there / "src" / "app.py"
        py = run([sys.executable, str(app)], cwd=tmp, env=self.env)
        for what, cmd in [("run", ["run"])] + ([("run --native", ["run", "--native"])] if "native" in self.kinds else []):
            r = run([str(self.snakehead), *cmd, str(app), "--build-dir", str(tmp / "data")], cwd=tmp, env=self.env)
            if (r.returncode, r.stdout) != (0, py.stdout):
                self.fail(f"__file__, {what}: exit status {r.returncode}, {r.stdout!r}, CPython {py.stdout!r}\n{r.stderr[-500:]}")
            else:
                print(f"ok   __file__, {what}", flush=True)
        moved = tmp / "moved \xe9"
        built = {}
        for kind in self.kinds:
            options = FORM[kind] + (["--release", "--debug=none"] if kind in ("native", "wasm") else [])
            b = run([str(self.snakehead), "build", str(app), "--build-dir", str(tmp / "data"), *options], cwd=tmp, env=self.env)
            if b.returncode != 0:
                self.fail(f"a program with data as {kind}: {b.stderr[-1000:]}")
                continue
            path = Path(b.stdout.strip())
            shutil.copytree(path.parent, moved / kind)
            built[kind] = moved / kind / path.name
        hidden = there.rename(tmp / "hidden")
        for kind, path in built.items():
            cmd = {"bytecode": [str(self.shvm), str(path)], "wasm": ["node", str(path)]}.get(kind, [str(path)])
            r = run(cmd, cwd=Path(tmp.anchor), env=self.env)
            want = py.stdout.replace(str(app), str(path.parent / "src" / "app.py"))
            here = [p.name for p in path.parent.glob(path.stem + ".*") if p.suffix in (path.suffix, ".wasm") and str(there).encode() in p.read_bytes()]
            shutil.rmtree(path.parent / "images")
            gone = run(cmd, cwd=Path(tmp.anchor), env=self.env)
            if (r.returncode, r.stdout) != (0, want):
                self.fail(f"a program with data, moved, as {kind}: exit status {r.returncode}, {r.stdout!r}, not {want!r}\n{r.stderr[-1000:]}")
            elif here:
                self.fail(f"a program with data as {kind}: the sources' path is in {here}")
            elif gone.returncode != 1 or not last_line(gone.stderr).startswith("FileNotFoundError: "):
                self.fail(f"a program without its data as {kind}: exit status {gone.returncode}, {gone.stderr[-500:]!r}")
            else:
                print(f"ok   a program with data, moved, as {kind}", flush=True)
        hidden.rename(there)
        for text in ('["../x"]', '["/etc"]', '["none.txt"]', '["."]'):
            (there / "snakehead.toml").write_text(f"[application]\ndata = {text}\n", encoding="utf-8")
            b = self.build(app, tmp / "data")
            if b.returncode == 0 or "data in [application] " not in b.stderr:
                self.fail(f"data={text}: exit status {b.returncode}, {b.stderr!r}")

    def libraries(self, tmp: Path) -> None:
        """Standard modules over C libraries: the build makes a shvm that has them, linked in, with their notices; one given
        without them is refused, and so is modules in [exports]"""
        src = tmp / "libraries" / "packs.py"
        src.parent.mkdir()
        src.write_text(LIBRARIES, encoding="utf-8")
        self.refused("a shvm without the C libraries", src, ["--vm", "--standalone"],
                     f"snakehead: error: {self.shvm}: it is built without the C libraries of the program's standard modules (zlib, hashlib): "
                     "runtime/vm/build.py --ship --native zlib --native hashlib makes one with them")
        env = {k: v for k, v in self.env.items() if k != "SNAKEHEAD_SHVM"}
        py = run([sys.executable, src.name], cwd=src.parent, env=env)
        b = run([str(self.snakehead), "build", src.name, "--vm", "--standalone"], cwd=src.parent, env=env)
        if b.returncode != 0:
            self.fail(f"a bundle with C libraries: {b.stderr[-1500:]}")
            return
        app = src.parent / b.stdout.strip()
        got = run([str(app)], cwd=tmp, env=env)
        notices = (app.parent / "THIRD-PARTY-NOTICES.txt").read_text(encoding="utf-8")
        shared = b"libz.so" in app.read_bytes()
        if (got.returncode, got.stdout) != (0, py.stdout) or "Jean-loup Gailly" not in notices or shared:
            self.fail(f"a bundle with C libraries: exit status {got.returncode}, {got.stdout!r}, {got.stderr[-500:]!r}; zlib's notice: "
                      f"{'Jean-loup Gailly' in notices}; needs libz.so: {shared}")
        else:
            print("ok   a bundle with C libraries", flush=True)
        (src.parent / "snakehead.toml").write_text('[exports]\nmodules = true\n', encoding="utf-8")
        for kind in ("bytecode", "bundle"):
            b = self.build(src, tmp / "registered", *FORM[kind])
            if b.returncode == 0 or "modules in [exports] of snakehead.toml" not in b.stderr or (tmp / "registered").exists():
                self.fail(f"modules = true in [exports] as {kind}: exit status {b.returncode}, {b.stderr!r}")
            else:
                print(f"ok   modules = true in [exports] as {kind}", flush=True)

    def warnings(self, tmp: Path) -> None:
        """A warning of the program comes once, and again with the next build"""
        src = tmp / "warns.py"
        src.write_text(WARNS, encoding="utf-8")
        for kind in self.kinds:
            for _ in range(2):
                b = self.build(src, tmp / "warns", *FORM[kind])
                if (b.returncode, b.stderr.count("warning: ")) != (0, 1):
                    self.fail(f"a warning as {kind}: exit status {b.returncode}, {b.stderr!r}")
                    return
        print("ok   a warning, once", flush=True)

    def project_file(self, tmp: Path) -> None:
        """The form in the project file and in the main file's comment, which the command line's replaces; run is of the VM"""
        src = tmp / "project" / "app.py"
        src.parent.mkdir()
        text = 'import sys\n\nprint("app", sys.argv[1:])\n'
        project = src.parent / "snakehead.toml"
        for says, comment, options, want in (('[build]\nvm = true\n', "", [], "bytecode/app.shbc"),
                                             ('[build]\nvm = true\nstandalone = true\n', "", [], "bundle-"),
                                             ('[build]\nvm = true\nstandalone = true\n', "", ["--vm"], "bytecode/app.shbc"),
                                             ('[build]\nvm = true\n', "", ["--standalone"], "bundle-"),
                                             ("", "# snakehead: vm\n", [], "bytecode/app.shbc"),
                                             ("", "# snakehead: vm\n", ["--vm", "--standalone"], "bundle-"),
                                             ('[build]\nvm = true\n', "", ["--native"], "-dev/app.exe"),
                                             ("", "# snakehead: vm, standalone\n", ["--native"], "-dev/app.exe")):
            if "--native" in options and "native" not in self.kinds:
                continue
            project.write_text(says, encoding="utf-8")
            src.write_text(comment + text, encoding="utf-8")
            b = self.build(src, tmp / "out", *options)
            what = f"{says.strip()}{comment.strip()} {' '.join(options)}".rstrip()
            if b.returncode != 0 or want not in b.stdout.replace("\\", "/") or len(b.stdout.splitlines()) != 1:
                self.fail(f"{what}: exit status {b.returncode}, {b.stdout!r}, not {want}\n{b.stderr[-1000:]}")
            else:
                print(f"ok   {what}", flush=True)
        project.write_text('[build]\nkind = "bytecode"\n', encoding="utf-8")
        b = self.build(src, tmp / "out")
        if b.returncode == 0 or "there is no kind in [build]" not in b.stderr:
            self.fail(f'kind = "bytecode": exit status {b.returncode}, {b.stderr!r}')
        project.write_text("", encoding="utf-8")
        for options in ([], ["--vm"]) + ((["--native"],) if "native" in self.kinds else ()):
            r = run([str(self.snakehead), "run", src.name, "--build-dir", str(tmp / "out"), *options, "--", "x", "y z"], cwd=src.parent, env=self.env)
            if (r.returncode, r.stdout) != (0, "app ['x', 'y z']\n"):
                self.fail(f"run {options}: exit status {r.returncode}, {r.stdout!r}\n{r.stderr[-1000:]}")
            else:
                print(f"ok   run {' '.join(options)}".rstrip(), flush=True)

        # native = true in [run]: seen by an int of 64 bits, which the VM has not
        project.write_text('[build]\nint = 64\n\n[run]\nnative = true\n', encoding="utf-8")
        for options, want in (([], (0, "")), (["--vm"], (1, "the register VM has Python's int only"))) if "native" in self.kinds else ():
            r = run([str(self.snakehead), "run", src.name, "--build-dir", str(tmp / "out"), *options], cwd=src.parent, env=self.env)
            if r.returncode != want[0] or want[1] not in r.stderr:
                self.fail(f"'[run]\nnative = true'{options}: exit status {r.returncode}, {r.stdout!r}\n{r.stderr[-1000:]}")
            else:
                print(f"ok   native = true in [run] {' '.join(options)}".rstrip(), flush=True)

    def put(self, tmp: Path) -> None:
        """build -o: a file, a directory that is there, and one that is made, with what the program needs beside it"""
        there = tmp / "put"
        (there / "texts").mkdir(parents=True)
        (there / "texts" / "one.txt").write_text("one\n", encoding="utf-8")
        (there / "snakehead.toml").write_text('[application]\nname = "Put"\ndata = ["texts"]\n', encoding="utf-8")
        src = there / "app.py"
        src.write_text('from pathlib import Path\n\n\ndef fails() -> None:\n    raise ValueError("here")\n\n\n'
                       'print((Path(__file__).parent / "texts" / "one.txt").read_text(encoding="utf-8"), end="")\nfails()\n', encoding="utf-8")
        text = src.read_text(encoding="utf-8")
        b = run([str(self.snakehead), "build", src.name, "--build-dir", "build", "-o", src.name], cwd=there, env=self.env)
        if b.returncode == 0 or last_line(b.stderr) != "snakehead: error: -o app.py is the program itself" or src.read_text(encoding="utf-8", errors="replace") != text:
            self.fail(f"-o the program itself: exit status {b.returncode}, {b.stderr[-500:]!r}")
            src.write_text(text, encoding="utf-8")
        exe = ".exe" if os.name == "nt" else ""
        (there / "is_there").mkdir()
        for kind in (k for k in self.kinds if k != "wasm"):
            name = "app.shbc" if kind == "bytecode" else "app" + exe
            for out, want in ((f"{kind}/some/new{exe}", f"{kind}/some/new{exe}"), ("is_there", f"is_there/{name}"), (f"{kind}/made/", f"{kind}/made/{name}")):
                b = self.build(src, there / "build", *FORM[kind], *(["--release"] if kind == "native" else []), "-o", out)
                got = there / b.stdout.strip()
                if b.returncode != 0 or got != there / want or not got.is_file() or not (got.parent / "THIRD-PARTY-NOTICES.txt").is_file():
                    self.fail(f"-o {out} as {kind}: exit status {b.returncode}, {b.stdout!r}, not {want}\n{b.stderr[-1000:]}")
                    continue
                r = run([str(self.shvm), str(got)] if kind == "bytecode" else [str(got)], cwd=tmp, env=self.env)
                if (r.returncode, r.stdout) != (1, "one\n") or 'raise ValueError("here")' not in r.stderr:   # (the source's line: of the .snkmap)
                    self.fail(f"-o {out} as {kind}: the program: exit status {r.returncode}, {r.stdout!r}\n{r.stderr[-1000:]}")
                else:
                    print(f"ok   -o {out} as {kind}", flush=True)


def main() -> int:
    ap = argparse.ArgumentParser(description="snakehead build: the same programs in each form")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--shvm", type=Path)
    ap.add_argument("--kind", action="append", choices=KINDS, help=f"these kinds only (default: {', '.join(DEFAULT)})")
    ap.add_argument("--vm-cases", action="store_true", help="also some of tests/vm/cases, as bytecode")
    ap.add_argument("--pack", action="store_true", help="tests/pack_test.py after it, with the same shvm")
    args = ap.parse_args()
    require_oracle("tests/build_kinds_test.py")
    kinds = args.kind or list(DEFAULT)
    shvm = args.shvm
    on_vm = any(k in ON_VM or k == "wasm" for k in kinds)   # (wasm: `snakehead run` of its programs is of the VM)
    if shvm is None and on_vm:
        # (a directory of its own: the CI runs vm_test.py at the same time)
        r = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py"), "--ship", "-o", str(ROOT / "build" / "vm-kinds")], capture_output=True, text=True)
        if r.returncode != 0:
            print(r.stdout + r.stderr + "FAIL: shvm does not build")
            return 1
        shvm = Path(r.stdout.strip().splitlines()[-1])
    t = Test(args.snakehead.resolve(), shvm and shvm.resolve(), kinds)
    with tempfile.TemporaryDirectory() as name:
        tmp = Path(name)
        odd = tmp / ODD_DIRECTORY
        odd.mkdir()
        programs = [(ROOT / p, a) for p, a in PROGRAMS]
        for own, (text, a) in OWN.items():
            (odd / own).write_text(text, encoding="utf-8")
            programs.append((odd / own, a))
        # (a build compiles with every core: two at a time)
        with ThreadPoolExecutor(2) as pool:
            work = [pool.submit(t.program, src, a, odd / "build" / src.stem) for src, a in programs]
            if args.vm_cases:
                work += [pool.submit(t.program, ROOT / "tests" / "vm" / "cases" / f"{c}.py", [], tmp / "cases" / c, ["bytecode"]) for c in VM_CASES]
            for f in work:
                f.result()
        if here := [k for k in ("bundle", "bytecode") if k in kinds]:
            (tmp / "memory.py").write_text(MEMORY, encoding="utf-8")
            t.program(tmp / "memory.py", [], tmp / "memory", here[:1])
        t.warnings(tmp)
        t.data(tmp)
        if "wasm" in kinds:
            t.wasm(tmp)
        if on_vm:
            t.errors(tmp)
        if "bytecode" in t.kinds:
            t.collectors(tmp)
        if "bundle" in t.kinds:
            t.libraries(tmp)
            t.hosted(tmp)
            t.damaged(tmp)
            t.macos(tmp)
        if on_vm:
            t.project_file(tmp)
        t.put(tmp)
    print("ALL OK" if not t.failures else f"{len(t.failures)} FAILED")
    packed = 0
    if args.pack:
        packed = subprocess.run([sys.executable, str(ROOT / "tests" / "pack_test.py"), "--snakehead", str(t.snakehead), "--shvm", str(t.shvm)]).returncode
    return 1 if t.failures or packed else 0


if __name__ == "__main__":
    sys.exit(main())
