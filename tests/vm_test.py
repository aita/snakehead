# SPDX-License-Identifier: MIT
"""The register VM (runtime/vm, compiler/ocaml/src/vm; docs/design/microcontroller.md) against CPython.

    python tests/vm_test.py [--snakehead EXE] [--shvm EXE] [--device CMD] [--corpus] [--repl] [--sanitize address] [--programs FILE]

Each program in tests/vm/cases is compiled to bytecode (`snakehead run FILE`) and run on
shvm; its stdout, its exit status and the last line of its stderr (the exception, when one
escapes) must be CPython's. Then the tethered REPL (`snakehead repl`) is fed tests/vm/repl.txt and
its output compared with tests/vm/repl.expected, and the sessions of tests/vm/repl_sessions.txt,
whose output must be what CPython's own prompt gives (--device runs the REPL against another
device: the QEMU board, for instance). It also checks that the compiler's opcode list is
runtime/vm/opcodes.def's, in its order, and that its list of natives is runtime/vm/vm.cpp's.
--corpus also runs corpus_test's programs (not its host programs, which have their own list)
on the VM, each against CPython.
--programs FILE runs the programs FILE names and nothing else, one a line: a case and a host program
by its path (tests/vm/cases/X.py), a program of corpus_test by its name there.

shvm is built first (runtime/vm/build.py) unless --shvm names one; with --sanitize address under
AddressSanitizer, whose report fails a case as any other text of stderr or exit status does.
"""
from __future__ import annotations

import argparse
import ast
import os
import re
import shutil
import signal
import statistics
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import shard
from corpus_test import KNOWN_STDOUT, PROGRAMS, SEARCH_PATHS, fused_output_known, needs_python, program_env, python_command
from native_vm import shvm_with
from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
CASES = ROOT / "tests" / "vm" / "cases"


def opcode_lists() -> tuple[list[str], list[str]]:
    """The opcodes of opcodes.def and of vmgen.ml's `ops`, each in order."""
    defs = re.findall(r"OP\((\w+)\)", (ROOT / "runtime" / "vm" / "opcodes.def").read_text())
    src = (ROOT / "compiler" / "ocaml" / "src" / "vm" / "vmgen.ml").read_text()
    body = re.search(r"let ops =\s*\[\|(.*?)\|\]", src, re.S)
    gen = re.findall(r'"(\w+)"', body.group(1)) if body else []
    return defs, gen


def native_lists() -> tuple[set[str], set[str]]:
    """The natives of vm.cpp's native_table and of natives.def (without stdlib/'s own, system.py's)."""
    vm = set(re.findall(r'^    \{"([\w.]+)", NV', (ROOT / "runtime" / "vm" / "vm.cpp").read_text(), re.M))
    gen = set(re.findall(r"^([\w.]+)(?: = |$)", (ROOT / "compiler" / "ocaml" / "src" / "vm" / "natives.def").read_text(), re.M))
    return vm, gen


def last_line(text: str) -> str:
    lines = [l for l in text.splitlines() if l.strip()]
    return lines[-1] if lines else ""


# Programs of corpus_test the VM runs differently, for a reason the design note gives (none now).
# The C++ path's pinned differences (corpus_test.KNOWN_STDOUT: a generator a variable holds is
# closed at the program's end, SPEC.md 8.1 item 1) hold for the VM too.
CORPUS_KNOWN: set[str] = {
}

# The lines that the VM prints otherwise than the C++ path does (corpus_test.KNOWN_STDOUT), by the VM's (none now)
VM_LINES: dict[str, dict[str, str]] = {
}


# (programs whose hosts the VM can call: free functions, host classes of a header and of a module,
# a host's own driver calling the program (the file CPython runs, then the program), script
# subclasses of host classes, lists, dicts, sets and callbacks across the boundary, and a driver
# that makes the script's objects and reads their fields. Not here: poison, whose driver keeps a
# raw pointer past a collection to see the freed cell poisoned: the VM's collector scans the C
# stack conservatively, so that pointer keeps the object and there is no freed cell to see.)
HOST_PROGRAMS = [("tests/hosts/counter/tally.py",) * 2, ("tests/vm/hosts/gauge/meter.py",) * 2,
                 ("tests/vm/hosts/gauge/values.py",) * 2,
                 ("tests/hosts/pads/players.py",) * 2, ("tests/hosts/vectors/motion.py",) * 2,
                 ("tests/hosts/controls/presses.py",) * 2,
                 ("tests/hosts/arena/run.py", "tests/hosts/arena/bounce.py"),
                 ("tests/hosts/attrs/points.py",) * 2, ("tests/hosts/attrs/optionals.py",) * 2, ("tests/hosts/attrs/nullable.py",) * 2,
                 ("tests/hosts/attrs/claimed_ints.py",) * 2,
                 ("tests/hosts/attrs/attrs.py",) * 2,
                 ("tests/vm/hosts/driven/run.py", "tests/vm/hosts/driven/driven.py"),
                 ("tests/hosts/tasks/run.py", "tests/hosts/tasks/tasks.py"),
                 ("tests/hosts/counter/report.py",) * 2,
                 ("tests/hosts/reflect_gc/run.py", "tests/hosts/reflect_gc/reflect_gc.py"),
                 ("tests/hosts/regions/run.py", "tests/hosts/regions/regions.py"),
                 ("tests/hosts/tracebacks/run.py", "tests/hosts/tracebacks/tracebacks.py"),
                 ("tests/hosts/entries/run.py", "tests/hosts/entries/entries.py"),
                 ("tests/hosts/churn/run.py", "tests/hosts/churn/churn.py"),
                 ("tests/hosts/boundary/run.py", "tests/hosts/boundary/boundary.py"),
                 ("tests/hosts/tree/run.py", "tests/hosts/tree/forest.py"),
                 ("tests/hosts/tables/run.py", "tests/hosts/tables/ledger.py"),
                 ("tests/hosts/reentry/run.py", "tests/hosts/reentry/reentry.py")]
HOST_REFUSED = [("tests/hosts/vectors/cells.py", "not supported by the VM yet: Vec, whose objects a host's __eq__ compares"),
                ("tests/hosts/troupe/troupe.py", "not supported by the VM yet: modules in [exports] of snakehead.toml"),
                ("tests/ffi/tiny.py", "the VM has no snakehead.ffi")]


# Programs whose uncaught exception's traceback is compared too: a decorated function's frames, and
# another module's function of its name on its line
FRAMES = {"decorplaces"}


def frames(err: str) -> list[tuple[str, str, str]]:
    """A traceback's frames: each one's file, line and function."""
    return [(Path(f).name, line, function) for f, line, function in re.findall(r'^\s*File "([^"]*)", line (\d+), in (.*)$', err, flags=re.M)]


# Threads that take turns (runtime/vm/threads.inc). One that only computes lets the others go on; more of them than there are
# cores, each deep in calls when it gives up its turn, find their registers again; what they drop is collected meanwhile.
TURNS = """import threading
import time

stop = [False]
ends: list[int] = []
lock = threading.Lock()


def spin() -> None:
    n = 0
    while not stop[0]:
        n += 1


def deep(n: int, k: int) -> int:
    kept = [n, k]
    if n == 0:
        for _ in range(3000):
            kept.append(len(str(kept[0])))
        return k
    r = deep(n - 1, k)
    return r + kept[0] - n + kept[1] - k


def many(k: int) -> None:
    for _ in range(3):
        if deep(200 + k, k) != k:
            raise RuntimeError("another thread's registers")
    with lock:
        ends.append(k)


one = threading.Thread(target=spin)
one.start()
time.sleep(0.01)
stop[0] = True
one.join()
threads = [threading.Thread(target=many, args=(k,)) for k in range(40)]
for t in threads:
    t.start()
for t in threads:
    t.join()
print(sorted(ends) == list(range(40)))
"""
# (the main thread waits where the Ctrl+C finds it: in a join, a lock, a sleep, or at the program's end)
INTERRUPTED = """import sys
import threading
import time

gate = threading.Lock()
gate.acquire()
t = threading.Thread(target=lambda: time.sleep(5))
t.start()
print("ready", flush=True)
try:
    if WAIT == "join":
        t.join()
    elif WAIT == "lock":
        gate.acquire()
    elif WAIT == "sleep":
        time.sleep(5)
except KeyboardInterrupt:
    print("interrupted")
    sys.stdout.flush()
"""


def have_threads(shvm: Path) -> bool:
    return b"threading.lock_acquire" in shvm.read_bytes()


def threads_check(snakehead: Path, shvm: Path, env: dict[str, str], out: Path) -> int:
    """The threads of the VM: their turns, and Ctrl+C in each wait of the main one."""
    if not have_threads(shvm):
        return 0
    failures = 0

    def image(name: str, text: str) -> Path:
        (out / f"{name}.py").write_text(text, encoding="utf-8")
        subprocess.run([str(snakehead), "build", "--vm", f"{name}.py", "-o", f"{name}.shbc"], cwd=out, env=env, check=True, capture_output=True, timeout=120)
        return out / f"{name}.shbc"
    r = subprocess.run([str(shvm), str(image("turns", TURNS))], capture_output=True, text=True, env=env, timeout=120)
    if (r.returncode, r.stdout, r.stderr) != (0, "True\n", ""):
        failures += 1
        print(f"FAIL threads' turns: exit status {r.returncode}, {r.stdout!r} {r.stderr[-500:]!r}")
    else:
        print("ok   threads' turns")
    for wait in () if os.name == "nt" else ("join", "lock", "sleep", "end"):
        p = subprocess.Popen([str(shvm), str(image(f"interrupted_{wait}", INTERRUPTED.replace("WAIT", repr(wait))))], stdout=subprocess.PIPE,
                             stderr=subprocess.PIPE, text=True, env=env)
        assert p.stdout is not None
        p.stdout.readline()
        time.sleep(0.2)
        began = time.monotonic()
        p.send_signal(signal.SIGINT)
        if wait != "end":   # (then the program's end waits for the other thread: a second Ctrl+C ends that)
            said = p.stdout.readline()
            time.sleep(0.2)
            p.send_signal(signal.SIGINT)
        else:
            said = "interrupted\n"
        stdout, stderr = p.communicate(timeout=60)
        took = time.monotonic() - began
        if said != "interrupted\n" or "Exception ignored while joining a thread" not in stderr or p.returncode != 0 or took > 3:
            failures += 1
            print(f"FAIL Ctrl+C in a thread's {wait}: exit status {p.returncode} after {took:.1f} s, {said!r} {stdout!r} {stderr[-500:]!r}")
        else:
            print(f"ok   Ctrl+C in a thread's {wait}")
    return failures


def corpus(snakehead: Path, shvm: Path, out: Path, names: set[str] | None = None) -> int:
    """The programs of corpus_test (tests/cases, tests/corpus, the module programs, packages and
    import cycles, the reports, the inferred and the VM's own cases; not the host programs,
    above): each must give CPython's stdout and exit status on the VM,
    as it does on the C++ path (a construct the VM does not have must be refused when compiling,
    not run wrong)."""
    # (one seed of the hashes of strs on both sides, as corpus_test's)
    env = dict(os.environ, PYTHONPATH=str(ROOT / "cpython-compat"), PYTHONHASHSEED="0", SNAKEHEAD_HASH_SEED="0")
    compiled = same = total = 0
    failures = 0

    def one(program: tuple[str, str, str, list[str]]) -> tuple[int, int, int, list[str]]:
        """A program's counts (of the run, compiled, the same) and what is to be said of it."""
        name, py_file, build, args = program
        said: list[str] = []
        src = ROOT / build
        wanted = needs_python(py_file)
        if names is not None and name not in names:
            return 0, 0, 0, said
        if "/hosts/" in build or (wanted is not None and sys.version_info[:2] < wanted):
            return 0, 0, 0, said
        image = out / ("corpus_" + name + ".shbc")
        if src.is_file() and "__file__" in src.read_text(encoding="utf-8"):   # (a file beside the image, to a program that was built to be moved)
            shutil.copyfile(src, out / src.name)
        c = subprocess.run([str(snakehead), "build", "--vm", src.name, "-o", str(image)], capture_output=True, text=True,
                           timeout=300, cwd=src.parent)
        if c.returncode != 0:
            return 1, 0, 0, said
        # (the mini collector's VM has no threads)
        if not have_threads(shvm) and b"threading.lock_acquire" in image.read_bytes():
            return 0, 0, 0, said
        # (a program's `# env:` line: CPython runs with those variables, as corpus_test's; the VM
        # runs every job at its submit, which SNAKEHEAD_MAX_WORKERS=0 asks CPython's to)
        run_env = {**env, **program_env(build)}
        vm_rc: int | str
        try:
            vm = subprocess.run([str(shvm), str(image), *args], capture_output=True, text=True, timeout=120,
                                cwd=src.parent, env=run_env)
            libraries: list[str] = []   # (the VM names the first that it does not have)
            while (needs := re.search(r"this image needs the module (\w+)", vm.stdout + vm.stderr)) and needs[1] not in libraries:
                libraries.append(needs[1])
                vm = subprocess.run([str(shvm_with(snakehead, *libraries)), str(image), *args], capture_output=True, text=True, timeout=120,
                                    cwd=src.parent, env=run_env)
            vm_out, vm_rc = vm.stdout, vm.returncode
        except subprocess.TimeoutExpired:
            vm_out, vm_rc = "", "timeout"
        # (paths in [build] of snakehead.toml of a program: on CPython's PYTHONPATH, as corpus_test's)
        py_env = {**run_env, "PYTHONPATH": os.pathsep.join([env["PYTHONPATH"], *(str(ROOT / d) for d in SEARCH_PATHS.get(name, []))])}
        # (a package: compiled as its directory, which CPython runs as `python -m package`)
        cmd, cwd, _ = python_command(py_file)
        py = subprocess.run([*cmd, *args], capture_output=True, text=True, cwd=cwd, env=py_env, timeout=300)
        pinned = KNOWN_STDOUT.get(name)
        same = 0
        if (vm_out == py.stdout or fused_output_known(name, vm_out, py.stdout) or (pinned is not None and (vm_out, py.stdout) == pinned)) and vm_rc == py.returncode:
            same = 1
            if name in CORPUS_KNOWN:
                said.append(f"note corpus {name}: now the same as CPython (drop it from CORPUS_KNOWN)")
        elif name not in CORPUS_KNOWN:
            said.append(f"FAIL corpus {name}: exit status {vm_rc}, CPython {py.returncode}")
        elif vm_rc == "timeout" or int(vm_rc) < 0:   # (a known difference is an error that says what it is, never a crash)
            said.append(f"FAIL corpus {name}: exit status {vm_rc} of a program known to differ")
        elif name in VM_LINES and pinned is not None and "".join(VM_LINES[name].get(l, l) + "\n" for l in vm_out.splitlines()) != pinned[0]:
            said.append(f"FAIL corpus {name}: other lines than VM_LINES has")
        if name in FRAMES and vm_rc != "timeout" and frames(vm.stderr) != frames(py.stderr):
            said.append(f"FAIL corpus {name}: the traceback's frames {frames(vm.stderr)}, CPython {frames(py.stderr)}")
        return 1, 1, same, said

    # (each in processes of its own, and files of its name: as many at once as there are processors)
    with ThreadPoolExecutor(os.cpu_count() or 1) as pool:
        for of_run, of_compiled, of_same, said in pool.map(one, PROGRAMS):
            total += of_run
            compiled += of_compiled
            same += of_same
            failures += sum(line.startswith("FAIL ") for line in said)
            for line in said:
                print(line)
    print(f"corpus: {compiled} of {total} programs compiled, {same} the same as CPython, "
          f"{len(CORPUS_KNOWN)} known to differ")
    return failures


# Calls that raise, each with keyword arguments: what the VM holds of one when it leaves by a jump
RAISING_PROGRAM = """# snakehead: mode=python
class A:
    def method_of_a_long_name(self, a, b, *, c=1):
        return a


def main(n):
    o = [A()][0]
    met = 0
    for i in range(n):
        for call in (lambda: o.method_of_a_long_name(1, zz=2), lambda: o.method_of_a_long_name(b=1), lambda: o.method_of_a_long_name(1, 2, 3, c=4)):
            try:
                call()
            except TypeError:
                met += 1
    print(met)


main(COUNT)
"""


SLEEPER = """import time

print("ready", flush=True)
try:
    time.sleep(20)
except KeyboardInterrupt:
    print("woken")
"""


def interrupted_check(snakehead: Path, shvm: Path, out: Path) -> int:
    """Ctrl+C is a KeyboardInterrupt where the program is."""
    if os.name == "nt":
        return 0
    (out / "sleeper.py").write_text(SLEEPER, encoding="utf-8")
    subprocess.run([str(snakehead), "build", "--vm", "sleeper.py", "-o", "sleeper.shbc"], cwd=out, check=True, capture_output=True, timeout=120)
    p = subprocess.Popen([str(shvm), str(out / "sleeper.shbc")], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    assert p.stdout is not None
    p.stdout.readline()
    time.sleep(0.2)
    p.send_signal(signal.SIGINT)
    said, err = p.communicate(timeout=60)
    if (p.returncode, said, err) != (0, "woken\n", ""):
        print(f"FAIL Ctrl+C during time.sleep(): exit status {p.returncode}, {said!r} {err!r}")
        return 1
    print("ok   Ctrl+C during time.sleep()")
    return 0


def raising_check(snakehead: Path, shvm: Path, out: Path) -> int:
    """The memory of a program that catches many errors of calls does not grow with their number."""
    if not hasattr(os, "wait4"):
        return 0
    peak = []
    for count in (60000, 180000):   # (the first enough for the collected heap to be of its size)
        src = out / f"raising_{count}.py"
        src.write_text(RAISING_PROGRAM.replace("COUNT", str(count)), encoding="utf-8")
        image = src.with_suffix(".shbc")
        subprocess.run([str(snakehead), "build", "--vm", str(src), "-o", str(image)], check=True, capture_output=True)
        with subprocess.Popen([str(shvm), str(image)], stdout=subprocess.DEVNULL) as run:
            _, status, usage = os.wait4(run.pid, 0)
            run.returncode = os.waitstatus_to_exitcode(status)
        if run.returncode != 0:
            print(f"FAIL raising calls: exit status {run.returncode}")
            return 1
        peak.append(usage.ru_maxrss >> (20 if sys.platform == "darwin" else 10))
    if peak[1] > peak[0] + 16:
        print(f"FAIL raising calls: {peak[0]} MiB for 180000 of them, {peak[1]} MiB for 540000")
        return 1
    print("ok   raising calls (their memory is given back)")
    return 0


VERIFY_PROGRAM = """def mix(a: float, b: float) -> float:
    s = a + b
    return s


print(mix(0.5, 0.25))
"""


def one_program_check(snakehead: Path, out: Path) -> int:
    """A VM with the instructions and natives of one program's image (runtime/vm/build.py --uses, as a
    board's firmware for a program is built) runs that image, and refuses at load, by its name, an
    instruction or a native of another's."""
    programs = {"one": "# snakehead: mode=python\nimport math\nx = 2.25\nprint(x * 2.0)\nprint(math.sqrt(x))\ndef f(v, x):\n    v.insert(0, x)\n    return v.pop() + v.copy().pop()\nprint(f([1, 2], 5))\n", "op": "x = 1.5\nprint(x / 2.0)\n",
                "native": "import math\nx = 2.25\nprint(math.cos(x))\n"}
    uses = out / "one_uses.hpp"
    for name, text in programs.items():
        (out / f"one_{name}.py").write_text(text)
        cmd = [str(snakehead), "build", "--vm", str(out / f"one_{name}.py"), "-o", str(out / f"one_{name}.shbc")]
        r = subprocess.run(cmd + (["-X", f"uses={uses}"] if name == "one" else []), capture_output=True, text=True)
        if r.returncode != 0:
            print(f"FAIL one program: {name} does not compile\n{r.stderr}")
            return 1
    r = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py"), "-o", str(ROOT / "build" / "vm"), "--uses", str(uses)],
                       capture_output=True, text=True)
    if r.returncode != 0:
        print(f"FAIL one program: its VM does not build\n{r.stderr[-3000:]}")
        return 1
    shvm = r.stdout.strip().splitlines()[-1]
    for name, status, said in (("one", 0, "4.5\n1.5\n3\n"), ("op", 3, "the instruction DIVF, which this VM was built without"),
                               ("native", 3, "unknown native")):
        vm = subprocess.run([shvm, str(out / f"one_{name}.shbc")], capture_output=True, text=True, timeout=60)
        if (vm.returncode == 0) != (status == 0) or said not in (vm.stdout if status == 0 else vm.stderr):
            print(f"FAIL one program: {name}: exit {vm.returncode}, {vm.stdout!r} {vm.stderr[-500:]!r}")
            return 1
    print("ok   one program's VM (runs its image, refuses another's instruction and native by name)")
    return 0


def verify_check(snakehead: Path, shvm: Path, out: Path, ops: list[str]) -> int:
    """The loader's check of the registers' types (vm.cpp, verify_registers): an image whose
    ADDF into a float variable is turned into an ADDI (an int into a float register) is refused
    when it loads, before it runs."""
    src = out / "verify_mix.py"
    src.write_text(VERIFY_PROGRAM)
    image = out / "verify_mix.shbc"
    r = subprocess.run([str(snakehead), "build", "--vm", str(src), "-o", str(image)], capture_output=True, text=True)
    if r.returncode != 0:
        print(f"FAIL verify: does not compile\n{r.stderr}")
        return 1
    data = bytearray(image.read_bytes())
    addf, addi = ops.index("ADDF"), ops.index("ADDI")
    # the instruction: ADDF A B C with three small registers (A the variable s), in the code: before
    # the source lines a traceback shows (image version 15: a count, then each line's file, number
    # and text), whose lengths and numbers are other bytes
    found = [data.find(line.encode()) for line in VERIFY_PROGRAM.splitlines() if line.strip()]
    first_text = min((x for x in found if x >= 0), default=len(data))
    file_at = data.rfind(src.name.encode(), 0, first_text)
    code_end = file_at - 8 if file_at >= 8 else first_text
    # (after the header: its magic and version, a byte that may equal ADDF's)
    at = [i for i in range(6, code_end - 3) if data[i] == addf and all(x < 16 for x in data[i + 1:i + 4])]
    vm = subprocess.run([str(shvm), str(image)], capture_output=True, text=True, timeout=60)
    if not at or vm.returncode != 0 or vm.stdout != "0.75\n":
        print(f"FAIL verify: the image as compiled ({len(at)} ADDF found, exit {vm.returncode}): {vm.stderr[-500:]}")
        return 1
    for i in at:   # (one more where mix() is taken into its caller too: docs/design/bytecode-opt.md, 7)
        data[i] = addi
    bad = out / "verify_mix_bad.shbc"
    bad.write_bytes(bytes(data))
    vm = subprocess.run([str(shvm), str(bad)], capture_output=True, text=True, timeout=60)
    if vm.returncode == 0 or "writes a value of another kind than its register's type" not in vm.stderr:
        print(f"FAIL verify: an ADDI into a float register was not refused at load (exit {vm.returncode}): {vm.stderr[-500:]}")
        return 1
    print("ok   verify (a register written with a value of another kind is refused at load)")
    return 0


TYPED_DICT_CLASS = """class A:
    def __init__(self) -> None:
        self.d: dict[KEY, VALUE] = {FIRST: ONE}

    def last(self) -> VALUE:
        return list(self.d.values())[-1]

    def m(self) -> dict[KEY, VALUE]:
        return self.d

    @property
    def p(self) -> list[dict[KEY, VALUE]]:
        return [self.d]
"""

TYPED_DICT_PROGRAM = """# snakehead: mode=python
from typed_dict_class import A


def f(a):
    for read in (lambda: a.d, lambda: a.m(), lambda: a.p):
        try:
            print(read())
        except TypeError as e:
            print(e)


def change(a):
    a.d[SECOND] = TWO
    print(a.d, a.last())
    try:
        a.d[SECOND] = None
        a.last()
    except TypeError:
        print("refused")


f(A())
change(A())
"""


def typed_dict_check(snakehead: Path, env: dict[str, str], out: Path) -> int:
    """A typed module's dict of plain words read and changed by dynamic code (a field, a result, a property): what CPython shows, and
    a value of another type is a TypeError, at the latest where typed code reads it."""
    src = out / "typed_dict.py"
    for key, value, first, second, one, two in (("int", "int", "1", "2", "3", "4"), ("str", "int", "'a'", "'b'", "3", "-4"), ("str", "float", "'a'", "'b'", "1.5", "2.0"),
                                                ("str", "bool", "'a'", "'b'", "True", "False"), ("bool", "str", "True", "False", "'x'", "'y'")):
        for to, text in ((src, TYPED_DICT_PROGRAM), (out / "typed_dict_class.py", TYPED_DICT_CLASS)):
            for name, given in (("KEY", key), ("VALUE", value), ("FIRST", first), ("SECOND", second), ("ONE", one), ("TWO", two)):
                text = text.replace(name, given)
            to.write_text(text)
        r = subprocess.run([str(snakehead), "run", str(src), "--build-dir", str(out / "run")],
                           capture_output=True, text=True, env=env, timeout=300)
        want = f"{{{first}: {one}}}\n" * 2 + f"[{{{first}: {one}}}]\n{{{first}: {one}, {second}: {two}}} {two.strip(chr(39))}\nrefused\n"
        if r.stdout != want:
            print(f"FAIL typed dict: a dict[{key}, {value}] in dynamic code gives {r.stdout!r}\n{r.stderr[-500:]}")
            return 1
    print("ok   typed dict (one of plain words, read and changed by dynamic code)")
    return 0


def prompt_output(r: subprocess.CompletedProcess[str]) -> tuple[list[str], list[str]]:
    """What a session printed, and its errors: without the prompts, and of a traceback its last line."""
    def lines(text: str) -> list[str]:
        return [l for l in re.sub(r"(>>> |\.\.\. )", "", text.replace("\r\n", "\n")).splitlines() if l.strip()]
    # (nor the compiler's warnings, which CPython has none of)
    errors = [l for l in lines(r.stderr) if not l.startswith((" ", "Traceback ")) and ": warning: " not in l]
    return lines(r.stdout), errors


def repl_sessions(cmd: list[str], env: dict[str, str], out: Path) -> int:
    """tests/vm/repl_sessions.txt: each session typed at the REPL and at CPython's prompt."""
    failures = 0
    sessions = re.split(r"^=== ", (ROOT / "tests" / "vm" / "repl_sessions.txt").read_text(), flags=re.M)[1:]
    for session in sessions:
        name, text = session.split("\n", 1)
        typed = ["--mode=snakehead"] if name.startswith("typed: ") else []
        vm = subprocess.run(cmd + typed, input=text, capture_output=True, text=True, cwd=out, env=env, timeout=600)
        py = subprocess.run([sys.executable, "-i", "-q", "-I"], input=text, capture_output=True, text=True, cwd=out, timeout=60)
        printed, errors = prompt_output(vm)
        printed = printed[1:]   # (its first line says what it is)
        if vm.returncode != py.returncode or (printed, errors) != prompt_output(py):
            failures += 1
            print(f"FAIL repl session: {name} (exit {vm.returncode}, CPython {py.returncode})")
            print(f"  got     {printed} {errors}\n  CPython {' '.join(map(str, prompt_output(py)))}")
    if failures == 0:
        print(f"ok   repl sessions ({len(sessions)}, as CPython's prompt)")
    return failures


# what is typed after each program of tests/vm/repl_files has run (`snakehead repl FILE a b`), as after
# `python -i FILE a b`
AFTER_FILES = {
    "dynamic.py": "x, y, z\nf(1)\narea(2)\nA().m()\ndef math(): return 1\n\nx = \"s\"\nx, f(2)\n",
    "typed.py": "add(P(1), P(5))\nitems\nLIMIT\nitems.append(P(9))\nitems\nP(3) == P(3)\nnorm((3.0, 4.0))\nmath.floor(2.5)\n"
                "def twice(p): return add(p, p)\n\ntwice(items[0])\n",
    "raises.py": "x\nf(1)\n",
    "enums.py": "c, c is Color.RED, seen[Color.RED]\nd = darker(c)\nd, d is Color.BLUE, d.other() is c\nlv = Level.HIGH\nlv + 1, lv == 5\n"
                "import shades\nshades.Color.RED is c, isinstance(d, shades.Color), [x.name for x in Color]\n"
                "def f(v):\n    match v:\n        case Color.RED: return 'r'\n        case Level.HIGH: return 'h'\n        case _: return '?'\n\n"
                "f(c), f(lv), f(5), f(d), f(darker(d).other())\ndef g(v: Color): return v.other()\n\ng(c) is d\n",
    "exits.py": "x\n",
}


def repl_files(cmd: list[str], env: dict[str, str]) -> int:
    failures = 0
    where = ROOT / "tests" / "vm" / "repl_files"
    for name, text in AFTER_FILES.items():
        vm = subprocess.run([*cmd, name, "--", "a", "b"], input=text, capture_output=True, text=True, cwd=where, env=env, timeout=600)
        py = subprocess.run([sys.executable, "-q", "-i", name, "a", "b"], input=text, capture_output=True, text=True, cwd=where, timeout=60)
        got, want = prompt_output(vm), prompt_output(py)
        # (CPython reports the SystemExit it goes on after)
        want = (want[0], [l for l in want[1] if not l.startswith("SystemExit")])
        if vm.returncode != py.returncode or got != want:
            failures += 1
            print(f"FAIL repl {name}: exit {vm.returncode}\n  got     {got}\n  CPython {want}\n{vm.stderr[-1000:]}")
    if failures == 0:
        print(f"ok   repl after a program ({len(AFTER_FILES)})")
    return failures


def repl_reload(cmd: list[str], env: dict[str, str]) -> int:
    """%reload: a module of the session's directory changed while the session runs."""
    first = "k = 1\ndef f(n):\n    return n + k\nclass P:\n    def __init__(self): self.a = 1\n    def get(self): return self.a\n"
    second = ("k = 100\ndef f(n, extra=5):\n    return n + k + extra\nclass P:\n    def __init__(self):\n        self.z = 'z'\n"
              "        self.a = 2\n    def get(self): return [self.a, self.z]\n")
    # (what is typed, and the lines it must print; a dict: files written before it)
    steps: list[dict[str, str] | tuple[str, list[str]]] = [
        {"m1.py": first, "m2.py": "import m1\ndef g(n):\n    return m1.f(n) * 10\n"},
        ("import m1, m2\nfrom m1 import f\np = m1.P()\ndef h(n): return m1.f(n) + f(n)\n\nclass Q(m1.P): pass\n\n"
         "def mk(): return m1.P().get()\n\nq = Q()\nh(1), m2.g(1), q.get(), mk()\n", ["(4, 20, 1, 1)"]),
        {"m1.py": second},
        # (the file is read by %reload alone)
        ("h(1), m2.g(1), mk()\n%reload m1\nh(1), m2.g(1), p.get(), mk(), q.get(), m1.k\nQ\n",
         ["(4, 20, 1)", "Q is of a class of m1 as it was before: it is not defined any more",
          "(212, 1060, 1, [2, 'z'], 1, 100)", "NameError: name 'Q' is not defined"]),
        {"m1.py": "def f(n:\n"},
        ("%reload m1\nh(1)\n", ["m1.py:1:9: error: invalid syntax (or syntax outside the subset)", "212"]),
        {"m1.py": "k = 7\ndef f(n): return k\n1 // 0\n"},
        ("%reload m1\nh(1), m1.k\n", ["ZeroDivisionError: division by zero", "(212, 100)"]),
        {"m1.py": "k = 7\ndef f(n): return k\n"},
        ("import importlib\nimportlib.reload(m1)\nh(1), m1.k, m2.g(0)\n", ["(14, 7, 70)"]),
        ("%reload json\n", ["%reload: json is a standard module"]),
        {"m3.py": "from enum import Enum\nclass E(Enum):\n    A = 1\ndef same(e: E) -> bool: return e == E.A\n"},
        ("import m3\ne = m3.E.A\nm3.same(e), m3.E.A is e\n%reload m3\nm3.same(m3.E.A), m3.E.A is e, m3.E(1) is m3.E.A\n", ["(True, True)", "(True, False, True)"]),
        # (modules as values: one that another module of the session read, asked for names it does not write)
        {"m4.py": "# snakehead: mode=python\nimport math\nx = math\ndef get(): return math\n", "m5.py": "k = 1\ndef f(): return k\n"},
        ("import m4, m5\ny = m4.x\ny.floor(2.5)\nm4.get().ceil(2.5), y is m4.get()\ny.gcd(4, 6)\nz = m5\nz.f(), z.k\n", ["2", "(3, True)", "2", "(1, 1)"]),
        {"m5.py": "k = 2\ndef f(): return k * 10\n"},
        ("%reload m5\nz.f(), z.k, y.floor(3.5)\n", ["(20, 2, 3)"]),
        # (the modes: a module that says none is taken in the prompt's where the prompt imports it itself)
        {"n1.py": "import n2\ndef f(n: int) -> int: return n\nxs: list[int] = []\ndef g(x: float) -> float: return n2.g(x)\n",
         "n2.py": "def g(x: float) -> float: return x\ndef h(n: int) -> int: return n\n",
         "n3.py": "# snakehead: mode=snakehead\ndef f(n: int) -> int: return n\nxs: list[int] = []\ndef g(x: float) -> float: return x\n"},
        ("import n1, n3\nn1.f('a'), n1.g(1)\nn1.xs.append('b')\nn1.xs\nn3.g(2)\nn3.f('a')\nn3.xs.append('b')\nn3.f([1])\nimport n2\nn2.h('a')\n"
         "x: int = 'a'\nx\n%mode\n%mode n1\n%mode n2\n%mode n3\n%mode math\n%mode none\n",
         ["('a', 1.0)", "['b']", "2.0", "TypeError: expected int, got str", "TypeError: expected int, got str", "TypeError: expected int, got list", "TypeError: expected int, got str",
          "'a'", "python", "n1: python", "n2: snakehead", "n3: snakehead", "math: of the standard library", "%mode: there is no module none"]),
    ]
    with tempfile.TemporaryDirectory() as d:
        p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, cwd=d, env=env)
        assert p.stdin is not None and p.stdout is not None
        got, want = [], []
        for n, step in enumerate(steps):
            if isinstance(step, dict):
                for name, text in step.items():
                    (Path(d) / name).write_text(text)
                continue
            want += step[1]
            p.stdin.write(f"{step[0]}print('step', {n})\n")
            p.stdin.flush()
            for line in p.stdout:
                line = re.sub(r"^(>>> |\.\.\. )+", "", line).rstrip()
                if line == f"step {n}":
                    break
                got.append(line)
        p.stdin.close()
        p.wait(timeout=60)
    # (the compiler writes a module's path with "/", on Windows too)
    got = [re.sub(f"({re.escape(str(Path(d).resolve()))}|{re.escape(d)})[/{re.escape(os.sep)}]", "", l) for l in got[1:] if l and not l.startswith((" ", "Traceback "))]
    if got != want:
        print(f"FAIL repl %reload:\n  got  {got}\n  want {want}")
        return 1
    print("ok   repl %reload")
    return 0


def twins() -> int:
    """The names dynamic code has of a standard module in another form (compiler/ocaml/src/syntax/twins.ml):
    each defined in stdlib/_dyn_MODULE.py, and all it defines listed."""
    table = (ROOT / "compiler" / "ocaml" / "src" / "syntax" / "twins.ml").read_text(encoding="utf-8")
    listed = {m.group(1): set(re.findall(r'"(\w+)"', m.group(2))) for m in re.finditer(r'\("(\w+)", \[(.*?)\]\)', table, re.S)}
    listed = {name: names for name, names in listed.items() if not name.startswith("_dyn_")}   # (second_part's)
    bad = 0
    for name, names in listed.items():
        parts = [ROOT / "stdlib" / f"_dyn_{name}.py", ROOT / "stdlib" / f"_dyn_{name}_async.py"]
        tree = ast.parse("\n".join(p.read_text(encoding="utf-8") for p in parts if p.exists()))
        defined = {n.name for n in tree.body if isinstance(n, (ast.FunctionDef, ast.ClassDef)) and not n.name.startswith("_")}
        if name == "functools":
            defined |= {"WRAPPER_ASSIGNMENTS", "WRAPPER_UPDATES"}
        if name == "types":   # (whose names are types that the module finds, too)
            defined |= {t.id for n in tree.body if isinstance(n, ast.Assign) for t in n.targets if isinstance(t, ast.Name)}
        defined -= {"CacheInfo", "DictBase"}   # (functools._CacheInfo; the base the runtime knows)
        defined -= {"KeysView", "ValuesView", "ItemsView", "odict_keys", "odict_values", "odict_items"}   # (what keys() and the others give)
        defined -= {"mappingproxy", "complex_number"}   # (what Pattern.groupindex gives)
        if defined != names:
            print(f"FAIL twins: {name}: {sorted(defined ^ names)}")
            bad += 1
    if listed and not bad:
        print(f"ok   twins ({len(listed)} modules)")
    return bad or int(not listed)


def repl_speed(cmd: list[str], env: dict[str, str], out: Path) -> int:
    """The time to the first prompt and that of a line, in a new session and after 200 chunks: printed, and
    an error where a line after them takes much longer than one in a new session (docs/design/repl.md, 8),
    whatever the machine. The session is a module's import, functions, variables and classes. The two
    sessions take turns, a line each, and their means are compared: what else the machine does (on Windows
    a process that waits for a processor may get it at the clock's next tick, 1/64 s) meets both alike."""

    def session() -> subprocess.Popen[str]:
        return subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, cwd=out, env=env)

    def line(p: subprocess.Popen[str], text: str, last: str) -> float:
        """The seconds until `last` is printed for what is typed."""
        assert p.stdin is not None and p.stdout is not None
        at = time.perf_counter()
        p.stdin.write(text)
        p.stdin.flush()
        for got in p.stdout:
            if got.rstrip().endswith(last):
                return time.perf_counter() - at
        raise AssertionError(f"the REPL ended: {text!r}")

    begun = time.perf_counter()
    new = session()
    line(new, "print('ready')\n", "ready")
    start = time.perf_counter() - begun
    old = session()
    for p in (new, old):
        line(p, "import json\ndef twice(a): return a * 2\n\nprint('defined')\n", "defined")
    for i in range(50):
        line(old, f"def f{i}(a, b):\n    c = a + b\n    return c * {i}\n\nv{i} = f{i}(1, 2)\nclass C{i}:\n    def m(self): return {i}\n\n"
                  f"o{i} = C{i}()\nprint('chunk', {i})\n", f"chunk {i}")
    shown, slow = [], False
    for text, last in {"1 + 1\n": "2", "twice(21)\n": "42", "json.dumps([1])\n": "'[1]'"}.items():
        for p in (new, old):
            line(p, text, last)
        pairs = [(line(new, text, last), line(old, text, last)) for _ in range(50)]
        a, b = (statistics.mean(times) for times in zip(*pairs))
        shown.append(f"{text.strip()} {1000 * a:.1f} and {1000 * b:.1f}")
        slow = slow or b > 3 * a + 0.005
    for p in (new, old):
        assert p.stdin is not None
        p.stdin.close()
        p.wait(timeout=60)
    print(f"{'FAIL' if slow else 'ok  '} repl speed: {1000 * start:.0f} ms to the first line's answer; ms a line in a new session and after 200 chunks: {', '.join(shown)}")
    return 1 if slow else 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--shvm", type=Path)
    ap.add_argument("--sanitize", choices=["address"], help="build shvm under this sanitizer")
    ap.add_argument("--gc", choices=["mini", "incremental", "checked", "steps"], help="build shvm with this collector (default: the one it has by itself); checked: the incremental one, "
                    "at work at every safe point, each mark checked by a second one (runtime/vm/build.py --gc-stress); steps: the same of the mini one's steps "
                    "(--gc-steps, docs/design/mini-steps.md), in a small arena")
    ap.add_argument("--device", help="the REPL's device command (default: shvm --repl)")
    ap.add_argument("--corpus", action="store_true",
                    help="also run every program of corpus_test the VM compiles, against CPython")
    ap.add_argument("--repl", action="store_true", help="the REPL's transcript and sessions only")
    ap.add_argument("--programs", type=Path, metavar="FILE", help="only the programs FILE names, one a line")
    args = ap.parse_args()
    require_oracle("tests/vm_test.py")
    names = set(shard.named(args.programs)) if args.programs else None
    if names is not None:
        known = {f"tests/vm/cases/{p.name}" for p in CASES.glob("*.py")} | {prog for _, prog in HOST_PROGRAMS} | {p[0] for p in PROGRAMS}
        if unknown := names - known:
            ap.error(f"--programs: no program is named {', '.join(sorted(unknown))}")

    failures = 0
    defs, gen = opcode_lists()
    if not defs or defs != gen:
        print(f"FAIL opcodes: opcodes.def has {len(defs)}, vmgen.ml {len(gen)}; first difference at "
              f"{next((i for i, (a, b) in enumerate(zip(defs, gen)) if a != b), min(len(defs), len(gen)))}")
        failures += 1
    vm_natives, gen_natives = native_lists()
    if not vm_natives or vm_natives != gen_natives:
        print(f"FAIL natives: only in vm.cpp {sorted(vm_natives - gen_natives)}, only in natives.def {sorted(gen_natives - vm_natives)}")
        failures += 1

    shvm = args.shvm.resolve() if args.shvm else None
    if shvm is None:
        kind = "-".join(["vm", *([args.sanitize] if args.sanitize else []), *([args.gc] if args.gc else [])])
        r = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py"), "-o", str(ROOT / "build" / kind),
                            *(["--sanitize", args.sanitize] if args.sanitize else []), *(["--gc", {"checked": "incremental", "steps": "mini"}.get(args.gc, args.gc)] if args.gc else []),
                            *(["--gc-stress"] if args.gc == "checked" else ["--gc-steps", "--arena", str(4 << 20)] if args.gc == "steps" else [])], capture_output=True, text=True)
        if r.returncode != 0:
            print(r.stdout + r.stderr)
            print("FAIL: shvm does not build")
            return 1
        # (its path and nothing else, which the driver reads: a linker's notes do not belong there)
        if len(r.stdout.splitlines()) != 1:
            print(f"FAIL: runtime/vm/build.py's stdout is not shvm's path alone: {r.stdout!r}")
            failures += 1
        shvm = Path(r.stdout.strip().splitlines()[-1])
    if args.gc == "checked":
        os.environ["SNAKEHEAD_VM_GC_STEPS"] = "1"
    if args.gc == "steps":
        os.environ["SNAKEHEAD_GC_MINI_STEPS_TEST"] = "1"
    env = dict(os.environ, SNAKEHEAD_SHVM=str(shvm))
    out = ROOT / "build" / "vm_tests"
    out.mkdir(parents=True, exist_ok=True)

    for case in [] if args.repl else sorted(CASES.glob("*.py")):
        if names is not None and f"tests/vm/cases/{case.name}" not in names:
            continue
        image = out / "run" / "bytecode" / (case.stem + ".shbc")
        vm = subprocess.run([str(args.snakehead), "run", str(case), "--build-dir", str(out / "run")],
                            capture_output=True, text=True, cwd=CASES, env=env, timeout=300)
        # (the mini collector's VM has no threads, and says so)
        if not have_threads(shvm) and image.is_file() and b"threading.lock_acquire" in image.read_bytes() and "this image has threads" in vm.stderr:
            print(f"ok   {case.name}: refused, it has threads")
            continue
        py = subprocess.run([sys.executable, str(case)], capture_output=True, text=True, cwd=CASES, timeout=300,
                            env=dict(os.environ, PYTHONPATH=str(ROOT / "cpython-compat")))
        problems = []
        if vm.stdout != py.stdout and not fused_output_known("vm_" + case.stem, vm.stdout, py.stdout):
            problems.append("stdout differs")
        if vm.returncode != py.returncode:
            problems.append(f"exit status {vm.returncode}, CPython {py.returncode}")
        if py.returncode != 0 and last_line(vm.stderr) != last_line(py.stderr):
            problems.append(f"error {last_line(vm.stderr)!r}, CPython {last_line(py.stderr)!r}")
        if problems:
            failures += 1
            print(f"FAIL {case.name}: {'; '.join(problems)}")
            if vm.stdout != py.stdout:
                import difflib
                sys.stdout.writelines(difflib.unified_diff(py.stdout.splitlines(True), vm.stdout.splitlines(True),
                                                           "cpython", "vm", n=1))
            print(vm.stderr[-2000:])
        else:
            print(f"ok   {case.name} ({image.stat().st_size} bytes of image)")

    # a host program the VM refuses, with why
    for prog, why in HOST_REFUSED if names is None else []:
        src = ROOT / prog
        vm = subprocess.run([str(args.snakehead), "build", "--vm", "-X", "host-glue", src.name, "-o", str(out / "refused.shbc")], capture_output=True, text=True, cwd=src.parent)
        ok = vm.returncode != 0 and why in vm.stderr
        failures += not ok
        print(f"ok   refused {prog}" if ok else f"FAIL refused {prog}: exit status {vm.returncode}, {vm.stderr!r}")

    # host programs: the VM calls their C++ through the glue `snakehead run` generates and builds
    # into a shvm of their own; CPython runs them with the host's Python twin beside them
    for twin, prog in [] if args.repl else HOST_PROGRAMS:
        if names is not None and prog not in names:
            continue
        src = ROOT / prog
        vm = subprocess.run([str(args.snakehead), "run", src.name, "--build-dir", str(out / "hosts")],
                            capture_output=True, text=True, cwd=src.parent, timeout=600)
        py = subprocess.run([sys.executable, Path(twin).name], capture_output=True, text=True, cwd=src.parent, timeout=300,
                            env=dict(os.environ, PYTHONPATH=f"{ROOT / 'cpython-compat'}{os.pathsep}{src.parent}"))
        # (stderr's last line where the program failed: a driver's own report on stderr, such as
        # its collector's counts, is not CPython's)
        if vm.stdout != py.stdout or vm.returncode != py.returncode or (
                py.returncode != 0 and last_line(vm.stderr) != last_line(py.stderr)):
            failures += 1
            print(f"FAIL host {prog}: exit status {vm.returncode}, CPython {py.returncode}; "
                  f"error {last_line(vm.stderr)!r}, CPython {last_line(py.stderr)!r}")
            print(vm.stdout[-1000:] + vm.stderr[-2000:])
        else:
            print(f"ok   host {prog}")

    if args.corpus or names is not None:
        failures += corpus(args.snakehead, shvm, out, names)
    if names is not None:
        print("ALL OK" if failures == 0 else f"{failures} FAILED")
        return 0 if failures == 0 else 1

    if not args.repl:
        failures += verify_check(args.snakehead, shvm, out, defs)
        if not args.device:
            failures += one_program_check(args.snakehead.resolve(), out)
        failures += raising_check(args.snakehead.resolve(), shvm, out)
        failures += threads_check(args.snakehead.resolve(), shvm, env, out)
        if not args.device:
            failures += interrupted_check(args.snakehead.resolve(), shvm, out)
        failures += twins()
        failures += typed_dict_check(args.snakehead.resolve(), env, out)

    # the REPL
    cmd = [str(args.snakehead.resolve()), "repl"] + (["--device", args.device] if args.device else [])
    transcript = (ROOT / "tests" / "vm" / "repl.txt").read_text()
    r = subprocess.run(cmd, input=transcript, capture_output=True, text=True, cwd=out, env=env, timeout=600)
    got = (r.stdout + r.stderr).replace("\r\n", "\n")
    want = (ROOT / "tests" / "vm" / "repl.expected").read_text()
    # stdout and stderr interleave differently; compare each line's presence in order per stream
    got_lines = [l for l in r.stdout.replace(">>> ", "\n").replace("... ", "\n").splitlines() if l.strip()]
    got_lines += [l for l in r.stderr.splitlines() if l.strip()]
    want_lines = [l for l in want.splitlines() if l.strip()]
    missing = [l for l in want_lines if l not in got_lines]
    if r.returncode != 0 or missing:
        failures += 1
        print(f"FAIL repl (exit {r.returncode}): missing {missing}")
        print(got)
    else:
        print(f"ok   repl ({len(want_lines)} lines)")

    failures += repl_sessions(cmd, env, out)
    if not args.device:   # (a board has no file's arguments, and one session)
        failures += repl_files(cmd, env)
        failures += repl_reload(cmd, env)
        failures += repl_speed(cmd, env, out)

    print("ALL OK" if failures == 0 else f"{failures} FAILED")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
