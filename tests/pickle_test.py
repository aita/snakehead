# SPDX-License-Identifier: MIT
"""pickle's streams, damaged ones among them, read by CPython's C unpickler and by Snakehead's (docs/design/pickle.md).

    python tests/pickle_test.py [--snakehead EXE] [--shvm EXE] [--sanitize address] [--compiled] [--fuzz N] [--seed S]

- --fuzz: N streams (default 20000): values of each protocol as CPython writes them, then with bytes changed, cut out,
  doubled and put in, with opcodes at random, and made of opcodes alone. Each is read by tests/pickle/streams.py under CPython
  and on the register VM (--compiled: compiled to C++ too): the same value, or the same exception with the same message.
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
from pathlib import Path
from typing import Any

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
PROGRAM = ROOT / "tests" / "pickle" / "streams.py"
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
              b"c__builtin__\nxrange\n(I0\nI3\nI1\ntR.", b"(i__builtin__\nlist\n.", b"(c__builtin__\nset\no.", b"c__builtin__\nunicode\n."]
    r = random.Random(seed)
    return whole + [damaged(r, whole) for _ in range(n)]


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
    if py_said.startswith("descriptor 'extend' for "):
        return kind == "AttributeError"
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
    ap.add_argument("--seed", type=int, default=1)
    args = ap.parse_args()
    require_oracle("tests/pickle_test.py")
    out = ROOT / "build" / "pickle_tests"
    out.mkdir(parents=True, exist_ok=True)

    made = streams(args.fuzz, args.seed)
    file = out / f"streams-{args.seed}-{args.fuzz}.bin"
    file.write_bytes(b"".join(len(s).to_bytes(4, "little") + s for s in made))
    env = dict(os.environ)
    shvm = args.shvm
    if shvm is None:
        kind = "vm" + (f"-{args.sanitize}" if args.sanitize else "")
        b = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py"), "-o", str(ROOT / "build" / kind), *(["--sanitize", args.sanitize] if args.sanitize else [])],
                           capture_output=True, text=True)
        if b.returncode != 0:
            print(b.stdout + b.stderr + "FAIL: shvm does not build")
            return 1
        shvm = Path(b.stdout.strip().splitlines()[-1])
    image = out / "streams.shbc"
    c = subprocess.run([str(args.snakehead), "vm", PROGRAM.name, "-o", str(image)], cwd=PROGRAM.parent, capture_output=True, text=True)
    if c.returncode != 0:
        print(c.stderr + "FAIL: streams.py does not compile for the VM")
        return 1
    engines = [("vm", [str(shvm), str(image), str(file)])]
    if args.compiled:
        if args.sanitize:
            env["SNAKEHEAD_CLANG_FLAGS"] = f"-fsanitize={args.sanitize}"
        where = out / ("cpp" + (f"-{args.sanitize}" if args.sanitize else ""))
        c = subprocess.run([str(args.snakehead), "build", PROGRAM.name, "-o", str(where)], cwd=PROGRAM.parent, capture_output=True, text=True, env=env)
        exe = next(where.rglob("streams.exe"), None)
        if c.returncode != 0 or exe is None:
            print(c.stdout + c.stderr + "FAIL: streams.py does not build")
            return 1
        engines.append(("cpp", [str(exe), str(file)]))

    py = subprocess.run([sys.executable, "-W", "ignore", str(PROGRAM), str(file)], capture_output=True, text=True, preexec_fn=little_memory)
    want = py.stdout.splitlines()
    if len(want) != len(made):
        print(f"FAIL: CPython read {len(want)} of {len(made)} streams\n{py.stderr[-2000:]}")
        return 1
    failures = 0
    for name, command in engines:
        run = subprocess.run(command, capture_output=True, text=True, env=dict(os.environ, ASAN_OPTIONS="detect_leaks=0"), preexec_fn=None if args.sanitize else little_memory)
        got = run.stdout.splitlines()
        if run.returncode != 0 or len(got) != len(made):
            failures += 1
            print(f"FAIL {name}: exit status {run.returncode} after {len(got)} of {len(made)} streams\n{run.stderr[-3000:]}")
            print(f"the stream: {made[len(got)][:400]!r}" if len(got) < len(made) else "")
        same = on_purpose = 0
        shown: dict[str, int] = {}
        for stream, a, b in zip(made, want, got):
            if a == b:
                same += 1
            elif allowed(stream, a.split(" ", 1)[1], b.split(" ", 1)[1]):
                on_purpose += 1
            else:
                failures += 1
                key = " | ".join(re.sub(r"'.*?'|\d+", "N", x.split(" ", 1)[1])[:50] for x in (a, b))
                shown[key] = shown.get(key, 0) + 1
                if shown[key] <= 2 and len(shown) <= 40:
                    print(f"differs ({name}) {stream[:120]!r}\n    CPython   {a[:300]}\n    Snakehead {b[:300]}")
        kinds = len({re.sub(r"[\d'].*", "", line.split(" ", 1)[1]) for line in want})
        print(f"{name}: {len(made)} streams, {same} the same, {on_purpose} different on purpose, {len(made) - same - on_purpose} wrong; {kinds} kinds of outcome")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
