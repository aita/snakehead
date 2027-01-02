# SPDX-License-Identifier: MIT
"""The register VM's record of what types come, and the profile made of it (docs/design/bytecode-aot.md, 5.1).

    python tests/vm_record_test.py [--shvm SHVM] [--snakehead EXE] [--corpus [--shard K/N]] [--jit N]

- a program whose profile is known; each way a program can end; one that is asked while it runs;
- code that was freed: the classes that came to it are in the record;
- the reader: records of several runs joined, a changed source, files that are damaged;
- --corpus: corpus_test's programs, each run once without the record and twice with it. What they print is the same; the two
  records are the same but for their counts (not compared: programs with threads, random numbers or other processes); and each instruction in them has one place in the source, or is
  the compiler's own (merge-pgo refuses one that is neither). --jit N: compiled after N counts (default: as always).

shvm is built first (runtime/vm/build.py) unless --shvm names one.
"""
from __future__ import annotations

import argparse
import os
import re
import signal
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import shard
from corpus_test import PROGRAMS, needs_python, program_env

ROOT = Path(__file__).resolve().parent.parent
failures = 0


def check(what: str, ok: bool, why: object = "") -> None:
    global failures
    failures += not ok
    print(f"{'ok  ' if ok else 'FAIL'} {what}" + ("" if ok else f": {why}"))


def without_counts(text: str) -> str:
    """A raw record without what may differ from one run to the next."""
    return re.sub(r"^(function\t.*|loop\t\d+)\t\d+([+~]?)$", r"\1\tN\2", text, flags=re.M)


class Tools:
    def __init__(self, snakehead: Path, shvm: Path, out: Path) -> None:
        self.snakehead, self.shvm, self.out = snakehead.resolve(), shvm.resolve(), out
        self.jit = True

    def compile(self, name: str, text: str) -> Path:
        src, image = self.out / f"{name}.py", self.out / f"{name}.shbc"
        src.write_text(text, encoding="utf-8")
        r = subprocess.run([str(self.snakehead), "build", "--vm", "--pgo-generate", str(src), "-o", str(image)], capture_output=True, text=True)
        if r.returncode != 0:
            raise SystemExit(f"{name} does not compile:\n{r.stderr}")
        return image

    def run(self, image: Path, *args: str, **env: str) -> tuple[subprocess.CompletedProcess[str], list[str]]:
        """A recorded run, and the texts of the records it wrote."""
        with tempfile.TemporaryDirectory(dir=self.out) as at:
            r = subprocess.run([str(self.shvm), str(image), *args], capture_output=True, text=True, timeout=120,
                               env={**os.environ, "SNAKEHEAD_PGO_GENERATE": f"{at}/r", **env})
            return r, [p.read_text(encoding="utf-8") for p in sorted(Path(at).iterdir())]

    def seen(self, *files: Path | str) -> subprocess.CompletedProcess[str]:
        """merge-pgo of files, or of texts."""
        with tempfile.TemporaryDirectory(dir=self.out) as at:
            paths = []
            for k, f in enumerate(files):
                if isinstance(f, str):
                    paths.append(Path(at) / f"text{k}")
                    paths[-1].write_text(f, encoding="utf-8")
                else:
                    paths.append(f)
            return subprocess.run([str(self.snakehead), "merge-pgo", *map(str, paths)], capture_output=True, text=True)


KNOWN = '''# snakehead: mode=python
class A:
    def __init__(self, x):
        self.x = x


class B(A):
    pass


class C(A):
    pass


class D(A):
    pass


class E(A):
    pass


def read(o):
    return o.x


def add(a, b):
    return a + b


def each(f, xs):
    for x in xs:
        f(x)


def call(f, x):
    return f(x)


def never(a):
    return a + 1


# (by a dict, so that the compiler does not know what is called with what)
table = {"read": read, "add": add, "each": each, "call": call, "never": never, "A": A}
for i in range(3000):
    table["add"](i, 1)
for i in range(3000):
    table["add"](0.5, i)
table["add"](2**40, 2**70)
table["add"]("a", "b")
table["each"](read, [A(1), B(2)] * 2000)
table["each"](read, [A(None), B(2.5), C("s"), D(4), E(5)])
for i in range(20):
    table["call"](table["read"], A(1))
    table["call"](table["A"], 1)
'''


def entry(profile: str, name: str) -> str:
    """A function's lines, without the digest."""
    m = re.search(rf"^function\t\w+\t{re.escape(name)}\t(\w+)\t(.*)\n((?:(?!function\t|end$).*\n)*)", profile, flags=re.M)
    return f"calls {m[2]}\n{m[3]}" if m else ""


def known(t: Tools) -> None:
    image = t.compile("known", KNOWN)
    places = Path(f"{image}.places")
    plain = subprocess.run([str(t.shvm), str(image)], capture_output=True, text=True)
    # (what a VM without the JIT records is what one with it does that is told to interpret)
    t.jit = "\njit: " in "\n" + subprocess.run([str(t.shvm), str(image)], capture_output=True, text=True, env={**os.environ, "SNAKEHEAD_VM_JIT": "stats"}).stderr
    for how in ("1000", "1", "50", "off") if t.jit else ("off",):
        r, texts = t.run(image, SNAKEHEAD_VM_JIT=how)
        again = t.run(image, SNAKEHEAD_VM_JIT=how)[1]
        p = t.seen(places, *texts)
        ok = (r.returncode, r.stdout) == (plain.returncode, plain.stdout) and len(texts) == 1 and p.returncode == 0
        check(f"known, {how}: recorded and read", ok, (r.returncode, len(texts), r.stderr[-300:], p.stderr[-300:]))
        if not ok:
            continue
        check(f"known, {how}: two runs, one text but for the counts", [*map(without_counts, texts)] == [*map(without_counts, again)])
        got = {f: entry(p.stdout, f) for f in ("read", "add", "each", "call", "never", "A.__init__")}
        check(f"known, {how}: a function that never ran has no entry", got["never"] == "", got["never"])
        # (at a window's start or as the cell learns: all five where there is a cell; more than four are kept as `more`)
        at = re.search(r"^at\t1\t11\tgetattr x\t0\t(\d+)~?\nfirst(.*)$", got["read"], flags=re.M)
        check(f"known, {how}: the classes at o.x", at is not None and "class:known.A\tclass:known.B" in at[2]
              and (how == "off" or at[2].endswith("\tmore")), got["read"])
        # (without the JIT by samples)
        calls = re.match(r"calls (\d+)(~?)\n", got["read"])
        check(f"known, {how}: calls counted", calls is not None and (1000 < int(calls[1]) < 9000 if how == "off" else int(calls[1]) == 4025), got["read"])
        add = re.search(r"^at\t1\t11\tadd\t0\t(\d+)~?\nfirst(.*)\nsecond(.*)$", got["add"], flags=re.M)
        check(f"known, {how}: a + b, of ints and floats", add is not None and (how == "off" or int(add[1]) == 6002) and {"int31", "float"} <= set(add[2].split("\t")), got["add"])
        value = re.search(r"^at\t1\t11\tcall\t0\t.*\n(?:first.*\n)?called(.*)$", got["call"], flags=re.M)
        check(f"known, {how}: which function a value was", value is not None and "function:known.read" in value[1] and "type:known.A" in value[1], got["call"])


ENDS = '''# snakehead: mode=python
import os
import sys


def f(x):
    return x + 1


g = {"f": f}["f"]
for i in range(10):
    g(i)
how = sys.argv[1]
if how == "exit":
    sys.exit(3)
if how == "raise":
    raise ValueError("no")
if how == "loop":
    print("runs", flush=True)
    while True:
        g(1)
'''


def ends(t: Tools) -> None:
    image = t.compile("ends", ENDS)
    for how, status in (("end", 0), ("exit", 3), ("raise", 1)):
        r, texts = t.run(image, how)
        check(f"a record at the program's end: {how}", r.returncode == status and len(texts) == 1 and "function\tends.f\t10\n" in texts[0] and texts[0].endswith("\nend\n"),
              (r.returncode, texts[:1]))
    r, texts = t.run(image, "end", SNAKEHEAD_PGO_GENERATE="")
    check("none where none is asked for", r.returncode == 0 and texts == [])
    r, texts = t.run(image, "end", SNAKEHEAD_PGO_GENERATE=str(t.out / "nowhere" / "r"))
    check("a file that cannot be written is said", r.returncode == 0 and "cannot be written" in r.stderr, r.stderr)
    if os.name == "nt":
        return
    for jit in ("1000", "off"):
        with tempfile.TemporaryDirectory(dir=t.out) as at:
            p = subprocess.Popen([str(t.shvm), str(image), "loop"], stdout=subprocess.PIPE, text=True,
                                 env={**os.environ, "SNAKEHEAD_PGO_GENERATE": f"{at}/r", "SNAKEHEAD_VM_JIT": jit})
            assert p.stdout is not None
            p.stdout.readline()
            written = Path(at) / f"r.{p.pid}"
            p.send_signal(signal.SIGUSR1)
            for _ in range(200):
                if written.exists():
                    break
                time.sleep(0.05)
            check(f"asked while it runs (SIGUSR1), JIT {jit}", written.exists() and p.poll() is None and "function\tends.f\t" in written.read_text())
            p.kill()
            p.wait()
            p.stdout.close()


def freed(t: Tools) -> None:
    """A function whose code is freed since another of its name is defined: the classes that its cells held."""
    text = ["class A:\n    def m(self):\n        return 1\n", "class B(A):\n    pass\n",
            "def f(xs):\n    t = 0\n    for x in xs:\n        t = t + x.m()\n    return t\n",
            # (compiled for A alone; B comes to the cell once)
            "f([A()] * 5000 + [B()] + [A()] * 100)", "def f(xs):\n    return 2\n", "def g(n):\n    return f(n)\n", "g([])", "def f(xs):\n    return 3\n", "g([])"]
    # (the REPL ends its device by a signal, so the record is asked for: at the next loop's safe point)
    with tempfile.TemporaryDirectory(dir=t.out) as at:
        device = Path(at) / "device"
        device.write_text(f'#!/bin/sh\necho $$ > "{at}/pid"\nexec "{t.shvm}" "$@"\n')
        device.chmod(0o755)
        p = subprocess.Popen([str(t.snakehead), "repl"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                             env={**os.environ, "SNAKEHEAD_SHVM": str(device), "SNAKEHEAD_VM_JIT": "stats", "SNAKEHEAD_PGO_GENERATE": f"{at}/r"})
        assert p.stdin is not None and p.stdout is not None
        p.stdin.write("\n".join(text) + "\nprint('typed')\n")
        p.stdin.flush()
        said = ""
        while "typed" not in said and (line := p.stdout.readline()):
            said += line
        pid = int((Path(at) / "pid").read_text())
        os.kill(pid, signal.SIGUSR1)
        out, err = p.communicate("for i in range(10): pass\n\nprint('end')\n", timeout=60)
        texts = [f.read_text() for f in Path(at).glob("r.*")]
    gone = max([int(n) for n in re.findall(r"jit: (\d+) functions' code freed", err)] or [0])
    check("freed code: its classes are in the record", "5101" in said and gone > 0 and len(texts) == 1
          and any(re.search(r"^first\t.*class:\S*\bA\b.*class:\S*\bB\b", x, flags=re.M) for x in texts), (said[-200:], gone, texts[0][:1500] if texts else ""))


def reader(t: Tools) -> None:
    image = t.compile("reader", "# snakehead: mode=python\nimport sys\n\n\ndef f(x):\n    return x + 1\n\n\ndef g(x):\n    return x * 2\n\n\n"
                                "t = {'f': f, 'g': g}\nfor i in range(9):\n    t['f'](1.5 if len(sys.argv) > 1 else 1)\n    t['g'](1)\n")
    places = Path(f"{image}.places")
    one, two = t.run(image)[1][0], t.run(image, "float")[1][0]
    both = t.seen(places, one, two).stdout
    check("two runs joined", "calls 18\n" in entry(both, "f") and re.search(r"^first\tfloat\tint31$", entry(both, "f"), flags=re.M) is not None, both)
    check("... in any order, and as profiles", both == t.seen(two, one, places).stdout == t.seen(t.seen(places, one).stdout, t.seen(places, two).stdout).stdout)
    check("a profile alone is itself", t.seen(both).stdout == both)
    # a line above f, and another g: f's entry is the same, g's has another digest
    changed = t.compile("reader", "# snakehead: mode=python\nimport sys\nimport os\n\n\ndef f(x):\n    return x + 1\n\n\ndef g(x):\n    return x * 3\n\n\n"
                                  "t = {'f': f, 'g': g}\nfor i in range(9):\n    t['f'](1)\n    t['g'](1)\n")
    new = t.seen(places, t.run(changed)[1][0]).stdout
    old = t.seen(both).stdout

    def digest(p: str, f: str) -> str:
        m = re.search(rf"^function\treader\t{f}\t(\w+)", p, flags=re.M)
        return m[1] if m else ""
    check("lines above a function change nothing for it, its own text does", digest(new, "f") == digest(old, "f") != "" and digest(new, "g") != digest(old, "g"))
    r = t.seen(places, one)
    check("a record of an image without its table is left out, and said", r.returncode == 0 and "table of places is not among" in r.stderr and "function" not in r.stdout, r)
    for what, text in (("cut short", both[:-4]), ("another file", "x\n"), ("a line too many", both.replace("end\n", "what\t1\nend\n")),
                       ("a number that is none", re.sub(r"^loop\t\d+", "loop\tx", both, flags=re.M))):
        r = t.seen(text)
        check(f"a damaged profile is refused: {what}", r.returncode == 1 and "snakehead" in r.stderr and "Fatal" not in r.stderr, r)
    # an instruction that the table does not have
    table = places.read_text()
    r = t.seen(re.sub(r"^at\t.*\n", "", table, flags=re.M), t.run(changed)[1][0])
    check("an instruction without a place is refused", r.returncode == 1 and "no place for the instruction" in r.stderr, r)
    pgo = t.out / "run.pgo"
    pgo.unlink(missing_ok=True)
    env = {**os.environ, "SNAKEHEAD_SHVM": str(t.shvm)}
    build = ["--build-dir", str(t.out / "build")]

    def snakehead(*words: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run([str(t.snakehead), *words], capture_output=True, text=True, env=env, cwd=t.out)
    r = snakehead("run", f"--pgo-generate={pgo}", *build, "reader.py")
    check("run --pgo-generate=PATH", r.returncode == 0 and pgo.exists() and [entry(pgo.read_text(), f) for f in "fg"] == [entry(new, f) for f in "fg"] != ["", ""]
          and not list(t.out.glob("run.pgo.*")), r)
    for words, said in ((("run", "--pgo-generate", "reader.py"), "--pgo-generate=PATH"),
                        (("run", "--native", "--pgo-generate=x.pgo", "reader.py"), "records on the VM so far"),
                        (("build", "--pgo-generate", "reader.py"), "write --vm"),
                        (("build", "--vm", "--pgo-generate=x.pgo", "reader.py"), "build runs nothing"),
                        (("build", "--vm", "--standalone", "--pgo-generate", "reader.py"), "--vm alone"),
                        (("merge-pgo",), "it needs a FILE")):
        r = snakehead(*words, *(build if words[0] != "merge-pgo" else []))
        check(f"refused: {' '.join(words)}", r.returncode != 0 and said in r.stderr, r)


def corpus(t: Tools, part: shard.Shard, jit: str) -> None:
    programs = [(name, ROOT / build, args) for name, py_file, build, args in PROGRAMS
                if "/hosts/" not in build and ((wanted := needs_python(py_file)) is None or sys.version_info[:2] >= wanted)]
    programs = part.of(programs)
    base = dict(os.environ, SNAKEHEAD_HASH_SEED="0", **({"SNAKEHEAD_VM_JIT": jit} if jit else {}))
    counts = {"run": 0, "places": 0, "own": 0, "chance": 0}

    def one(program: tuple[str, Path, list[str]]) -> list[str]:
        name, src, args = program
        image = t.out / f"corpus_{name}.shbc"
        c = subprocess.run([str(t.snakehead), "build", "--vm", "--pgo-generate", src.name, "-o", str(image)], capture_output=True, text=True, timeout=300, cwd=src.parent)
        if c.returncode != 0:
            return []
        env = {**base, **program_env(str(src.relative_to(ROOT)))}
        runs, texts = [], []
        with tempfile.TemporaryDirectory(dir=t.out) as at:
            for k in range(3):
                try:
                    r = subprocess.run([str(t.shvm), str(image), *args], capture_output=True, text=True, timeout=120, cwd=src.parent,
                                       env=env if k == 0 else {**env, "SNAKEHEAD_PGO_GENERATE": f"{at}/{k}"})
                except subprocess.TimeoutExpired:
                    return [f"FAIL {name}: more than 120 s"] if k > 0 else []
                if "this image needs the module" in r.stdout + r.stderr:
                    return []
                runs.append((r.returncode, r.stdout))
            files = sorted(Path(at).iterdir())
            texts = [f.read_text(encoding="utf-8") for f in files]
            said = []
            seen = subprocess.run([str(t.snakehead), "merge-pgo", f"{image}.places", *map(str, files)], capture_output=True, text=True)
        counts["run"] += 1
        # (what comes with a thread, a random number or another process's output is another thing in each run: read, and not compared)
        by_chance = b"threading." in image.read_bytes() or any(re.search(r"^function\t(random|subprocess)\.", x, flags=re.M) for x in texts)
        if runs[0] != runs[1]:
            # (a program that prints an address or a time differs from itself)
            again = subprocess.run([str(t.shvm), str(image), *args], capture_output=True, text=True, timeout=120, cwd=src.parent, env=env)
            if (again.returncode, again.stdout) == runs[0]:
                said.append(f"FAIL {name}: another output while it is recorded")
        if len(texts) != 2:
            said.append(f"FAIL {name}: {len(texts)} records of 2 (exit status {runs[1][0]})")
        elif not by_chance and without_counts(texts[0]) != without_counts(texts[1]):
            a, b = (without_counts(x).splitlines() for x in texts)
            said.append(f"FAIL {name}: two runs differ: {next((x, y) for x, y in zip([*a, ''], [*b, '']) if x != y)}")
        if seen.returncode != 0:
            said.append(f"FAIL {name}: merge-pgo: {seen.stderr[-300:]}")
        counts["chance"] += by_chance
        table = Path(f"{image}.places").read_text(encoding="utf-8")
        counts["places"] += len(re.findall(r"^at\t", table, flags=re.M))
        counts["own"] += len(re.findall(r"^own\t", table, flags=re.M))
        image.unlink()
        Path(f"{image}.places").unlink()
        return said

    global failures
    with ThreadPoolExecutor(os.cpu_count() or 1) as pool:
        for said in pool.map(one, programs):
            failures += len(said)
            for line in said:
                print(line)
    print(f"corpus: {counts['run']} of {len(programs)} programs recorded, {counts['chance']} with threads, random numbers or processes, whose records are not compared; of the instructions that may be, {counts['places']} have a place and {counts['own']} are the compiler's own")
    if counts["run"] < len(programs) // 2:
        check("more than half of the corpus runs", False)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--shvm", type=Path)
    ap.add_argument("--corpus", action="store_true", help="the corpus's programs instead of the cases here")
    ap.add_argument("--jit", default="", help="SNAKEHEAD_VM_JIT of the corpus's runs")
    shard.add_option(ap)
    a = ap.parse_args()
    if a.shvm is None:
        built = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py")], capture_output=True, text=True)
        if built.returncode != 0:
            print(built.stdout + built.stderr + "FAIL: shvm does not build")
            return 1
        a.shvm = Path(built.stdout.strip().splitlines()[-1])
    out = ROOT / "build" / ("vm_record_tests" + (a.shard.suffix if a.corpus else ""))
    out.mkdir(parents=True, exist_ok=True)
    t = Tools(a.snakehead, a.shvm, out)
    if a.corpus:
        corpus(t, a.shard, a.jit)
    else:
        known(t)
        ends(t)
        if t.jit:
            freed(t)
        reader(t)
    print("ALL OK" if failures == 0 else f"{failures} FAILED")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
