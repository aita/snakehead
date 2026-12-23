# SPDX-License-Identifier: MIT
"""stdlib/re against CPython's re (docs/design/re.md).

    python tests/re_test.py [--snakehead EXE] [--release] [--vm] [--build DIR] [--random N] [--seed S]

The code: tests/re/code.py, compiled by Snakehead, gives what the ported parser and compiler make
of every pattern of tests/re/patterns.jsonl, and each must be what CPython 3.14 makes: the code
word for word, the flags, the groups, or the error with its text and its place. The patterns are
those CPython's own test_re.py compiles (its re_tests.py included), taken once by running it; a
line is [KIND, FLAGS, PATTERN], KIND s for a str or b for a bytes pattern, written in latin-1.
With --vm the program runs on the register VM instead.

--random N also compares N patterns made from those at random (--seed S: which): two spliced,
pieces deleted, doubled or replaced, other flags. A difference is reduced to a short pattern.
"""
from __future__ import annotations

import argparse
import contextlib
import io
import json
import os
import random
import re
import subprocess
import sys
import warnings
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
HERE = ROOT / "tests" / "re"

from re import _compiler, _parser  # type: ignore[attr-defined]  # noqa: E402

Case = tuple[str, int, str]   # kind, flags, pattern



def left_out(case: Case) -> bool:
    """A pattern whose answer is another by design: named characters need unicodedata."""
    return case[0] == "s" and "\\N" in case[2]


def patterns() -> list[Case]:
    lines = (HERE / "patterns.jsonl").read_text(encoding="ascii").splitlines()
    # (without re.DEBUG, whose text is compared apart)
    return [(k, f & ~re.DEBUG.value, p) for k, f, p in map(json.loads, lines)]


def ascii_of(text: str) -> str:
    return text.replace("\n", "\\n").replace("\r", "\\r").encode("ascii", "backslashreplace").decode("ascii")


def expected(case: Case) -> str:
    """CPython's answer, as tests/re/code.py writes it."""
    kind, flags, text = case
    try:
        p = _parser.parse(text if kind == "s" else text.encode("latin-1"), flags)
        code = _compiler._code(p, flags)
    except re.PatternError as e:
        return f"PatternError {ascii_of(e.msg)} {ascii_of(str(e))} {e.pos} {e.lineno} {e.colno}"
    except (ValueError, OverflowError) as e:
        return f"{type(e).__name__} {e}"
    except RecursionError:
        return "RecursionError"
    names = ",".join(f"{ascii_of(k)}={v}" for k, v in p.state.groupdict.items())
    return f"{flags | p.state.flags} {p.state.groups - 1} {names} " + " ".join(str(int(w)) for w in code)


def expected_dump(case: Case) -> str:
    """The tree and the code as re.DEBUG prints them."""
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        p = _parser.parse(case[2], case[1])
        p.dump()
        print()
        _compiler.dis(_compiler._code(p, case[1]))
    return out.getvalue()


def argument(case: Case) -> str:
    return f"{case[0]}:{case[1]}:" + ".".join(f"{ord(c):x}" for c in case[2])


def built(a: argparse.Namespace, program: Path) -> list[str]:
    """The command that runs [program], built."""
    env = {**os.environ, "PYTHONUTF8": "1"}
    if a.vm:
        image = a.build / (program.stem + ".shbc")
        image.parent.mkdir(parents=True, exist_ok=True)
        r = subprocess.run([a.snakehead, "vm", program, "-o", image], capture_output=True, text=True, env=env)
        if r.returncode == 0 and "SNAKEHEAD_SHVM" not in os.environ:
            b = subprocess.run([sys.executable, ROOT / "runtime" / "vm" / "build.py", "-o", ROOT / "build" / "vm"],
                               capture_output=True, text=True, env=env)
            if b.returncode != 0:
                sys.exit(b.stdout + b.stderr)
        command = [os.environ.get("SNAKEHEAD_SHVM", str(ROOT / "build" / "vm" / "shvm")), str(image)]
    else:
        profile = "release" if a.release else "dev"
        r = subprocess.run([a.snakehead, "build", program, "-o", a.build, f"--{profile}"], capture_output=True, text=True, env=env)
        command = r.stdout.split("\n")[-2:-1]   # (the executable's path, the last line)
    if r.returncode != 0 or not command:
        sys.exit(f"{program.name} does not build:\n{r.stdout}{r.stderr}")
    return command


def answers(command: list[str], args: list[str]) -> str:
    r = subprocess.run([*command, *args], capture_output=True, text=True, encoding="utf-8")
    if r.returncode != 0:
        sys.exit(f"{command[0]} failed ({r.returncode}) on one of {len(args)} patterns, the first {args[0]}:\n"
                 f"{r.stdout[-500:]}{r.stderr[-3000:]}")
    return r.stdout


def codes(command: list[str], cases: list[Case]) -> list[str]:
    size = 150   # (a command line is at most 32767 characters on Windows)
    parts = [cases[i:i + size] for i in range(0, len(cases), size)]
    with ThreadPoolExecutor(os.cpu_count()) as ex:
        got = ex.map(lambda part: answers(command, [argument(c) for c in part]).split("\n")[:-1], parts)
        lines = [line for part in got for line in part]
    if len(lines) != len(cases):
        sys.exit(f"{len(lines)} answers for {len(cases)} patterns")
    return lines


PIECES = [r"\d", r"\W", r"\b", r"\1", "(?:", "(?=", "(?<=", "(?<!", "(?>", "(?i:", "(?-i:", "(?P<n>", "(?P=n)", "(?(1)", "(", ")", "|",
          "*", "+", "?", "{2,3}", "{,2}", "*?", "++", "[", "]", "[^", "-", "^", "$", ".", "\u0130", "\u017f", "K", "s", "i",
          "\u03c3", "\U00010428", "[\u0400-\u04ff\U00010400-\U00010430]", "\\", "a", "ab", "\n", " ", "#"]


def random_case(rng: random.Random, seeds: list[Case]) -> Case:
    kind, flags, text = rng.choice(seeds)
    if rng.random() < 0.5:
        other = rng.choice(seeds)[2]
        text = text[:rng.randrange(len(text) + 1)] + other[rng.randrange(len(other) + 1):]
    for _ in range(rng.randrange(4)):
        i = rng.randrange(len(text) + 1)
        j = min(len(text), i + rng.randrange(4))
        text = text[:i] + rng.choice(["", text[i:j] * 2, rng.choice(PIECES), rng.choice(PIECES)]) + text[j:]
    if rng.random() < 0.5:
        flags = rng.choice([0, 2, 8, 16, 64, 256, 258, 2 | 8, 4, 6, 32, 34])
    if kind == "b":
        text = "".join(c for c in text if ord(c) < 256)
    return (kind, flags, text)


def reduced(command: list[str], case: Case) -> Case:
    """The shortest pattern found by deleting pieces that still gives another answer."""
    kind, flags, text = case
    size = max(1, len(text) // 2)
    while size > 0:
        tries = [(kind, flags, text[:i] + text[i + size:]) for i in range(0, len(text), size)]
        tries = [t for t in tries if not left_out(t)]
        wrong = [t for t, line in zip(tries, codes(command, tries)) if line != expected(t)]
        if wrong:
            text = min(wrong, key=lambda t: len(t[2]))[2]
            size = min(size, max(1, len(text) // 2))
        else:
            size //= 2
    return (kind, flags, text)


def compare_codes(command: list[str], cases: list[Case], reduce: bool) -> int:
    failed = 0
    for case, line in zip(cases, codes(command, cases)):
        want = expected(case)
        if line != want:
            failed += 1
            if failed > 20:
                continue
            if reduce:
                case = reduced(command, case)
                want, line = expected(case), codes(command, [case])[0]
            print(f"FAIL code of {case}\n    CPython:   {want[:400]}\n    Snakehead: {line[:400]}")
    return failed


def test_random(command: list[str], count: int, seed: int) -> int:
    seeds = [c for c in patterns() if len(c[2]) <= 80]
    rng = random.Random(seed)
    cases = [c for c in (random_case(rng, seeds) for _ in range(count)) if not left_out(c)]
    failed = compare_codes(command, cases, True)
    good = sum(expected(c)[0].isdigit() for c in cases)
    print(f"the code of {len(cases) - failed} of {len(cases)} random patterns (seed {seed}, {good} of them valid) is CPython's")
    return failed


def test_code(command: list[str]) -> int:
    cases = [c for c in patterns() if not left_out(c)]
    failed = compare_codes(command, cases, False)
    print(f"the code of {len(cases) - failed} of {len(cases)} patterns is CPython's")

    # re.DEBUG's text, of the patterns that compile and hold something to show
    dumped = [c for c in cases if c[0] == "s" and len(c[2]) > 6 and expected(c)[0].isdigit()][::8]
    wrong = 0
    with ThreadPoolExecutor(os.cpu_count()) as ex:
        texts = list(ex.map(lambda c: answers(command, [argument(("d", c[1], c[2]))]), dumped))
    for case, text in zip(dumped, texts):
        if text != expected_dump(case):
            wrong += 1
            if wrong <= 5:
                print(f"FAIL re.DEBUG of {case}\n--- CPython\n{expected_dump(case)}\n--- Snakehead\n{text}")
    print(f"re.DEBUG's text of {len(dumped) - wrong} of {len(dumped)} patterns is CPython's")
    return failed + wrong


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--snakehead", default=str(ROOT / "_build" / "default" / "compiler" / "bin" / "main.exe"))
    p.add_argument("--release", action="store_true")
    p.add_argument("--vm", action="store_true")
    p.add_argument("--build", type=Path, default=ROOT / "build" / "re_test")
    p.add_argument("--random", type=int, default=0, metavar="N")
    p.add_argument("--seed", type=int, default=1)
    a = p.parse_args()
    require_oracle("tests/re_test.py")
    warnings.simplefilter("ignore")
    command = built(a, HERE / "code.py")
    failed = test_code(command)
    if a.random:
        failed += test_random(command, a.random, a.seed)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
