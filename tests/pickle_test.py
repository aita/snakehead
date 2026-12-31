# SPDX-License-Identifier: MIT
"""pickle's streams, damaged ones among them, read by CPython's C unpickler and by Snakehead's (docs/design/pickle.md).

    python tests/pickle_test.py [--snakehead EXE] [--shvm EXE] [--sanitize address] [--compiled] [--fuzz N] [--seed S]

- --fuzz: N streams (default 20000): values of each protocol as CPython writes them, then with bytes changed, cut out,
  doubled and put in, with opcodes at random, and made of opcodes alone. Each is read by tests/pickle/streams.py under CPython
  and on the register VM (--compiled: compiled to C++ too): the same value, or the same exception with the same message.
- As many streams of objects (tests/pickle/shapes.py), read by tests/pickle/objects.py: where both give a value it is the same one, read by
  typed code; where CPython gives one Snakehead may refuse it, with a message (what a field's hint does not take, an attribute that is
  missing): the test counts these, and an undamaged stream is none of them.
- tests/pickle/edges.py and reached.py on each engine: their lines are those of edges.txt and reached.txt (--update writes them), where a refusal names its reason.
- --graphs: N random graphs of objects (tests/pickle/tangles.py), shared, round and deep, in typed fields and others, with some great ones:
  graphs.py reads each, writes it again, changes every object and writes that: the bytes are CPython's, so that what is one object is
  one, or the graph is refused, which only one where a list that typed code holds is in two places may be. In a limited time.
- Where Snakehead's differs on purpose, `allowed` says how; a line that no rule allows fails the test. It never ends the program.

With --sanitize address shvm and the compiled program are built under Clang's AddressSanitizer. Not in the CI.
"""
from __future__ import annotations

import argparse
import os
import pickle
import random
import re
import resource
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
HERE = ROOT / "tests" / "pickle"
OPCODES = [getattr(pickle, n)[0] for n in dir(pickle) if n.isupper() and isinstance(getattr(pickle, n), bytes) and len(getattr(pickle, n)) == 1]


def values() -> list[Any]:
    loop: list[Any] = [1]
    loop.append(loop)
    ring: dict[Any, Any] = {"a": 1}
    ring["ring"] = ring
    inner: list[Any] = []
    pair = (1, inner)
    inner.append(pair)
    shared = [1, "two"]
    return [None, True, 0, 255, 65535, -1, 2**31, -2**70, 2**2100, 1.5, float("inf"), "", "abc", "é\n\\\U0001f600", "x" * 300, b"", b"abc\xff", b"y" * 300,
            bytearray(b"abc"), bytearray(), (), (1,), (1, 2), (1, 2, 3), (1, 2, 3, 4), [], [1], [1, 2, 3], {}, {1: 2}, {"a": [1], "b": (2, 3)},
            {1, 2, 3}, frozenset({4, 5}), set(), range(3), range(1, 9, 2), int, [str, list, type(None)], loop, ring, pair, [shared, shared],
            {(1, 2): [3.5, None], None: {"k": b"v"}}, [[i, str(i)] for i in range(40)]]


def damaged(r: random.Random, seeds: list[bytes]) -> bytes:
    kind = r.randrange(10)
    if kind == 0:   # opcodes alone, with small arguments
        out = bytearray()
        for _ in range(r.randrange(1, 14)):
            op = r.choice(OPCODES)
            out.append(op)
            if r.random() < 0.6:
                out += r.choice([b"", b"\x00", b"\x01", b"\x02a", b"1\n", b"0\n", b"\x03\x00\x00\x00abc", b"ab\n", b"\x08" + b"\x00" * 7])
        return bytes(out + b".")
    data = bytearray(r.choice(seeds))
    for _ in range(r.choice([1, 1, 1, 2, 4])):
        at = r.randrange(len(data) + 1)
        how = r.randrange(7)
        if how == 0 and data:
            data[at % len(data)] = r.randrange(256)
        elif how == 1 and data:
            data[at % len(data)] = r.choice(OPCODES)
        elif how == 2:
            del data[at:at + r.randrange(1, 5)]
        elif how == 3:
            data[at:at] = bytes(r.choice(OPCODES) for _ in range(r.randrange(1, 4)))
        elif how == 4:
            data[at:at] = data[at:at + r.randrange(1, 12)]
        elif how == 5 and data:
            data[at % len(data)] ^= 1 << r.randrange(8)
        elif how == 6 and r.random() < 0.3:
            data = data[:at]
    return bytes(data)


def streams(n: int, seed: int) -> list[bytes]:
    whole = [pickle.dumps(v, p) for v in values() for p in range(6)]
    # what Python 2 wrote
    whole += [b"S'abc\\n\\x41\\101'\np0\n.", b'S"a\'b"\n.', b"U\x03abc.", b"T\x03\x00\x00\x00abc.", b"(lp0\nI1\naI01\na.", b"(dp0\nS'a'\nI1\ns.", b"L12L\n.",
              b"I0\r\n.", b"I1 \n.", b"I 1\n.", b"I+1\n.", b"I01\r\n.", b"I\x001\n.", b"I1\x00\n.", b"I0\x001\n.", b"I\x00\n.", b"\x80\x03cbuiltins\ntype\nN\x85RN\x85R.", b"\x80\x03cbuiltins\ntype\nN\x85R)R.",
              b"c__builtin__\nxrange\n(I0\nI3\nI1\ntR.", b"(i__builtin__\nlist\n.", b"(c__builtin__\nset\no.", b"c__builtin__\nunicode\n."]
    r = random.Random(seed)
    return whole + [damaged(r, whole) for _ in range(n)]


def object_streams(n: int, seed: int) -> tuple[list[bytes], int]:
    """Streams of objects: the undamaged ones first, and how many these are"""
    sys.path.insert(0, str(HERE))
    import made  # type: ignore[import-not-found]
    whole = [pickle.dumps(v, p) for v in made.made() for p in range(6)]
    r = random.Random(seed)
    return whole + [damaged(r, whole) for _ in range(n)], len(whole)


def graphs(n: int, seed: int) -> tuple[list[bytes], list[bool]]:
    """Streams of random graphs of objects, and whether each must be read"""
    sys.path.insert(0, str(HERE))
    import tangles  # type: ignore[import-not-found]
    streams, must = tangles.tangles(n, seed)
    return streams, must


def allowed(stream: bytes, py: str, ours: str) -> bool:
    """Whether the outcome is one that Snakehead gives on purpose where CPython's is [py]"""
    kind, _, said = ours.partition(": ")
    py_kind, _, py_said = py.partition(": ")
    if kind == "ModuleNotFoundError":   # CPython imports the module, or has none of the name either
        return py_kind == kind or "that the program holds" in said
    if kind == "UnpicklingError" and "that pickle of Snakehead loads" in said:
        return py_kind != "AttributeError" or "_codecs" in said
    # a text CPython's says more of
    if kind == py_kind and said and py_said.startswith(said):
        return True
    # the length is looked at before the memory is asked for, and the memo is a dict, not an array as long as its greatest index
    if py_kind == "MemoryError":
        return True
    # a call that writes no value of these types: a TypeError in both, where CPython's is of the call's own (a method
    # of a type, given the items of a list, among them)
    if "with these arguments is not supported by Snakehead's pickle" in said:
        return True
    if py_said.startswith(("descriptor 'extend' for ", "list.extend() takes ", "bytearray.extend() takes ")):
        return kind == "AttributeError"
    # the function itself, whose text has a name and an address
    if py.startswith("builtin_function_or_method <built-in function "):
        return ours.startswith("function <function ")
    # what docs/stdlib.md says of pickle and of the codecs
    return ours == "UnpicklingError: a buffer made readonly is not supported by Snakehead yet" or ours.startswith("LookupError: unknown encoding: ")


def little_memory() -> None:
    """For a child process: a stream that asks for more than this is a MemoryError"""
    resource.setrlimit(resource.RLIMIT_AS, (4 << 30, 4 << 30))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--shvm", type=Path)
    ap.add_argument("--sanitize", choices=["address"])
    ap.add_argument("--compiled", action="store_true", help="the program compiled to C++ too")
    ap.add_argument("--fuzz", type=int, default=20000, metavar="N")
    ap.add_argument("--graphs", type=int, default=3000, metavar="N", help="random graphs of objects")
    ap.add_argument("--limit", type=float, default=120, metavar="S", help="the seconds that an engine has for the graphs")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--update", action="store_true", help="write tests/pickle/edges.txt and reached.txt")
    args = ap.parse_args()
    require_oracle("tests/pickle_test.py")
    out = ROOT / "build" / "pickle_tests"
    out.mkdir(parents=True, exist_ok=True)

    # (the order of strs in a set)
    os.environ["PYTHONHASHSEED"] = os.environ["SNAKEHEAD_HASH_SEED"] = "0"
    env = dict(os.environ)
    shvm = args.shvm.resolve() if args.shvm else None
    if shvm is None:
        kind = "vm" + (f"-{args.sanitize}" if args.sanitize else "")
        b = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py"), "-o", str(ROOT / "build" / kind), *(["--sanitize", args.sanitize] if args.sanitize else [])],
                           capture_output=True, text=True)
        if b.returncode != 0:
            print(b.stdout + b.stderr + "FAIL: shvm does not build")
            return 1
        shvm = Path(b.stdout.strip().splitlines()[-1])
    failures = edges("edges", args, shvm, out, env) + edges("reached", args, shvm, out, env)
    for program in ("streams", "objects", "graphs"):
        source = HERE / f"{program}.py"
        whole = 0
        must: list[bool] = []
        if program == "streams":
            made = streams(args.fuzz, args.seed)
        elif program == "graphs":
            made, must = graphs(args.graphs, args.seed)
        else:
            made, whole = object_streams(args.fuzz, args.seed)
        file = out / f"{program}-{args.seed}-{args.fuzz}.bin"
        file.write_bytes(b"".join(len(s).to_bytes(4, "little") + s for s in made))
        image = out / f"{program}.shbc"
        c = subprocess.run([str(args.snakehead), "build", "--vm", source.name, "-o", str(image)], cwd=HERE, capture_output=True, text=True)
        if c.returncode != 0:
            print(c.stderr + f"FAIL: {source.name} does not compile for the VM")
            return 1
        engines = [("vm", [str(shvm), str(image), str(file)])]
        if args.compiled:
            if args.sanitize:
                env["SNAKEHEAD_CLANG_FLAGS"] = f"-fsanitize={args.sanitize}"
            where = out / ("cpp" + (f"-{args.sanitize}" if args.sanitize else ""))
            c = subprocess.run([str(args.snakehead), "build", source.name, "--build-dir", str(where)], cwd=HERE, capture_output=True, text=True, env=env)
            exe = next(where.rglob(f"{program}.exe"), None)
            if c.returncode != 0 or exe is None:
                print(c.stdout + c.stderr + f"FAIL: {source.name} does not build")
                return 1
            engines.append(("cpp", [str(exe), str(file)]))
        py = subprocess.run([sys.executable, "-W", "ignore", str(source), str(file)], capture_output=True, text=True, preexec_fn=little_memory)
        want = py.stdout.splitlines()
        if len(want) != len(made):
            print(f"FAIL: CPython read {len(want)} of {len(made)} streams\n{py.stderr[-2000:]}")
            return 1
        for name, command in engines:
            start = time.monotonic()
            try:
                run = subprocess.run(command, capture_output=True, text=True, env=dict(os.environ, ASAN_OPTIONS="detect_leaks=0"),
                                     preexec_fn=None if args.sanitize else little_memory, timeout=args.limit if program == "graphs" else None)
            except subprocess.TimeoutExpired as e:
                failures += 1
                print(f"FAIL {name}: {program}: {len((e.stdout or b'').splitlines())} of {len(made)} streams in {args.limit} s")
                continue
            took = time.monotonic() - start
            got = run.stdout.splitlines()
            if run.returncode != 0 or len(got) != len(made):
                failures += 1
                print(f"FAIL {name}: exit status {run.returncode} after {len(got)} of {len(made)} streams\n{run.stderr[-3000:]}")
                print(f"the stream: {made[len(got)][:400]!r}" if len(got) < len(made) else "")
            if program == "graphs":
                failures += compare_graphs(name, made, must, want, got, took)
            else:
                failures += compare(program, name, made, whole, want, got)
    return 1 if failures else 0


def edges(program: str, args: argparse.Namespace, shvm: Path, out: Path, env: dict[str, str]) -> int:
    """A program of tests/pickle on each engine, against its text"""
    text = HERE / f"{program}.txt"
    command = [str(args.snakehead), "run", f"{program}.py", "--build-dir", str(out / f"{program}_vm")]
    runs = [("vm", subprocess.run(command, cwd=HERE, capture_output=True, text=True, env=dict(env, SNAKEHEAD_SHVM=str(shvm))))]
    if args.compiled:
        runs.append(("cpp", subprocess.run([str(args.snakehead), "run", "--native", f"{program}.py", "--build-dir", str(out / program)], cwd=HERE, capture_output=True, text=True, env=env)))
    if args.update:
        text.write_text(runs[0][1].stdout, encoding="utf-8")
    failures = 0
    for engine, run in runs:
        # (each engine refuses these in its own words: a typed Enum in a field, and a class that compiled code alone holds by value)
        want, got = ([line for line in t.splitlines() if not line.startswith(("an Enum's member", "a value before its attributes raises UnpicklingError"))] for t in (text.read_text(encoding="utf-8"), run.stdout))
        failures += run.returncode != 0 or want != got
        print(f"{program}, {engine}: " + (f"as {program}.txt" if run.returncode == 0 and want == got else f"FAIL\n{run.stderr[-2000:]}"
              + "\n".join(f"- {a}\n+ {b}" for a, b in zip(want, got) if a != b)))
    return failures


def compare_graphs(engine: str, made: list[bytes], must: list[bool], want: list[str], got: list[str], took: float) -> int:
    """The same: a graph gives what it gives in CPython, or is refused where a list that typed code holds is in two places (the VM: or where
    it is given a dict of a type that it does not take yet)"""
    same = refused = wrong = 0
    for n, (stream, a, b) in enumerate(zip(made, want, got)):
        if a == b:
            same += 1
        elif not a.split(" ", 2)[1] == "!" and ((not must[n] and "pickle of Snakehead does not load that yet" in b)
                                                or (engine == "vm" and "is not supported in the VM yet" in b)):
            refused += 1
        else:
            wrong += 1
            if wrong <= 5:
                print(f"differs (graphs, {engine}, {'must be read' if must[n] else 'may be refused'}) {len(stream)} bytes {stream[:1500]!r}\n"
                      f"    CPython   {a[:1500]}\n    Snakehead {b[:1500]}")
    print(f"graphs, {engine}: {len(made)} streams, {same} the same, {refused} refused, {wrong} wrong; {took:.1f} s")
    return wrong


def compare(program: str, engine: str, made: list[bytes], whole: int, want: list[str], got: list[str]) -> int:
    """How many outcomes are wrong, some of them printed, and the counts"""
    same = on_purpose = wrong = 0
    shown: dict[str, int] = {}
    for n, (stream, a, b) in enumerate(zip(made, want, got)):
        py, ours = a.split(" ", 1)[1], b.split(" ", 1)[1]
        if a == b or (program == "objects" and (py[0] == ours[0] == "!" or py == "! MemoryError: ")):
            same += 1
        elif (ours[0] == "!" and n >= whole) if program == "objects" else allowed(stream, py, ours):
            on_purpose += 1
        else:
            wrong += 1
            key = " | ".join(re.sub(r"'.*?'|\d+", "N", x)[:50] for x in (py, ours))
            shown[key] = shown.get(key, 0) + 1
            if shown[key] <= 2 and len(shown) <= 40:
                print(f"differs ({program}, {engine}) {stream[:120]!r}\n    CPython   {a[:300]}\n    Snakehead {b[:300]}")
    kinds = len({re.sub(r"[\d'].*", "", line.split(" ", 1)[1]) for line in want})
    values = sum(line.split(" ", 1)[1][0] == "=" for line in got)
    print(f"{program}, {engine}: {len(made)} streams, {same} the same, {on_purpose} different on purpose, {wrong} wrong; {kinds} kinds of outcome"
          + (f"; {values} values" if program == "objects" else ""))
    return wrong


if __name__ == "__main__":
    sys.exit(main())
