# SPDX-License-Identifier: MIT
"""stdlib/re against CPython's re (docs/design/re.md).

    python tests/re_test.py [--snakehead EXE] [--release] [--vm] [--build DIR] [--random N] [--seed S]

The code: tests/re/code.py, compiled by Snakehead, gives what the ported parser and compiler make
of every pattern of tests/re/patterns.jsonl, and each must be what CPython 3.14 makes: the code
word for word, the flags, the groups, or the error with its text and its place. The patterns are
those CPython's own test_re.py compiles (its re_tests.py included), taken once by running it; a
line is [KIND, FLAGS, PATTERN], KIND s for a str or b for a bytes pattern, written in latin-1.
The matches: tests/re/match.py gives where a pattern matches a text (match, fullmatch and every match
of finditer, with the groups' spans and lastindex), of the pairs of tests/re/texts.jsonl, those
test_re.py uses (a line is [KIND, FLAGS, PATTERN, TEXT]), and each must be CPython's.
The module: tests/re/module.py gives everything the functions of re and the methods of Pattern and
Match give for a pattern, a text, a replacement, a count, a pos and an endpos: of those pairs, and of
the other calls test_re.py makes (tests/re/calls.jsonl, by tests/re/record.py). CPython runs the
same file.
Long texts (tests/re/long.py) take memory, not the stack.
With --vm the programs run on the register VM instead.

--random N also compares N patterns made from those at random (--seed S: which): two spliced,
pieces deleted, doubled or replaced, other flags; and N such patterns with short texts made of
their characters, for the matches and for the module, there with replacements at random too. A
difference is reduced to a short pattern (and text).
"""
from __future__ import annotations

import argparse
import contextlib
import importlib
import io
import itertools
import json
import os
import random
import re
import signal
import subprocess
import sys
import warnings
from concurrent.futures import ProcessPoolExecutor, ThreadPoolExecutor
from pathlib import Path
from typing import Any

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
    return f"{case[0]}:{case[1]}:{chars(case[2])}"


def built(a: argparse.Namespace, program: Path) -> list[str]:
    """The command that runs [program], built."""
    env = {**os.environ, "PYTHONUTF8": "1"}
    if a.vm:
        image = a.build / (program.stem + ".shbc")
        image.parent.mkdir(parents=True, exist_ok=True)
        r = subprocess.run([a.snakehead, "build", "--vm", program, "-o", image], capture_output=True, text=True, env=env)
        if r.returncode == 0 and "SNAKEHEAD_SHVM" not in os.environ:
            b = subprocess.run([sys.executable, ROOT / "runtime" / "vm" / "build.py", "-o", ROOT / "build" / "vm"],
                               capture_output=True, text=True, env=env)
            if b.returncode != 0:
                sys.exit(b.stdout + b.stderr)
        command = [os.environ.get("SNAKEHEAD_SHVM", str(ROOT / "build" / "vm" / "shvm")), str(image)]
    else:
        profile = "release" if a.release else "dev"
        r = subprocess.run([a.snakehead, "build", program, "--build-dir", a.build, f"--profile={profile}"], capture_output=True, text=True, env=env)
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


def chars(text: str) -> str:
    return ".".join(f"{ord(c):x}" for c in text)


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


# -- the matches -----------------------------------------------------------------------------------

Pair = tuple[str, int, str, str, int, int]   # kind, flags, pattern, text, pos, endpos
FAR = 1 << 40


def spans(m: re.Match[str] | re.Match[bytes] | None) -> str:
    if m is None:
        return "None"
    groups = ["x" if s < 0 else f"{s}-{e}" for s, e in m.regs[1:]]
    return ",".join([f"{m.start()}-{m.end()}", *groups, str(m.lastindex if m.lastindex is not None else -1)])


class TooLong(Exception):
    pass


def expected_match(pair: Pair) -> str | None:
    """CPython's answer, as tests/re/match.py writes it; None of a pattern that is an error, or
    one that takes too long."""
    kind, flags, pattern, text, pos, endpos = pair
    old: object = None
    warnings.simplefilter("ignore")
    if hasattr(signal, "SIGALRM"):
        def stop(*_: object) -> None:
            raise TooLong
        old = signal.signal(signal.SIGALRM, stop)
        signal.setitimer(signal.ITIMER_REAL, 0.2)
    try:
        if kind == "s":
            p: re.Pattern[Any] = re.compile(pattern, flags)
            t: Any = text
        else:
            p = re.compile(pattern.encode("latin-1"), flags)
            t = text.encode("latin-1")
        found = [spans(m) for m in itertools.islice(p.finditer(t, pos, endpos), 50)]
        return f"m:{spans(p.match(t, pos, endpos))} f:{spans(p.fullmatch(t, pos, endpos))} i:" + "".join(f + " " for f in found)
    except (re.PatternError, ValueError, OverflowError, RecursionError, TooLong):
        return None
    finally:
        if old is not None:
            signal.setitimer(signal.ITIMER_REAL, 0)
            signal.signal(signal.SIGALRM, old)  # type: ignore[arg-type]


def matches(command: list[str], pairs: list[Pair]) -> list[str]:
    size = 60
    parts = [pairs[i:i + size] for i in range(0, len(pairs), size)]

    def ask(part: list[Pair]) -> list[str]:
        args = [x for k, f, p, t, a, b in part for x in (k, str(f), chars(p), chars(t), str(a), str(b))]
        return answers(command, args).split("\n")[:-1]
    with ThreadPoolExecutor(os.cpu_count()) as ex:
        lines = [line for part in ex.map(ask, parts) for line in part]
    if len(lines) != len(pairs):
        sys.exit(f"{len(lines)} answers for {len(pairs)} pairs")
    return lines


def reduced_pair(command: list[str], pair: Pair) -> Pair:
    """The shortest pattern and text found by deleting pieces that still give another answer."""
    changed = True
    while changed:
        changed = False
        for part in (2, 3):
            size = max(1, len(str(pair[part])) // 2)
            while size > 0:
                text = str(pair[part])
                tries = [(*pair[:part], text[:i] + text[i + size:], *pair[part + 1:]) for i in range(0, len(text), size)]
                good = [(t, w) for t in tries if (w := expected_match(t)) is not None and not left_out(t[:3])]  # type: ignore[arg-type]
                wrong = [t for (t, w), line in zip(good, matches(command, [t for t, _ in good])) if line != w]  # type: ignore[misc]
                if wrong:
                    pair = min(wrong, key=lambda t: len(t[part]))  # type: ignore[assignment,arg-type]
                    changed = True
                else:
                    size //= 2
        for plain in ((*pair[:4], 0, FAR), (pair[0], 0, *pair[2:])):
            if plain != pair and (w := expected_match(plain)) is not None and matches(command, [plain]) != [w]:
                pair = plain
                changed = True
    return pair


def compare_matches(command: list[str], pairs: list[Pair], what: str) -> int:
    with ProcessPoolExecutor(os.cpu_count()) as ex:
        want = list(ex.map(expected_match, pairs, chunksize=200))
    good = [(p, w) for p, w in zip(pairs, want) if w is not None]
    failed = 0
    for (pair, w), line in zip(good, matches(command, [p for p, _ in good])):
        if line != w:
            failed += 1
            if failed <= 12:
                pair = reduced_pair(command, pair)
                print(f"FAIL match of {pair}\n    CPython:   {expected_match(pair)}\n    Snakehead: {matches(command, [pair])[0]}")
    print(f"the matches of {len(good) - failed} of {len(good)} {what} are CPython's")
    return failed


def pairs() -> list[Pair]:
    lines = (HERE / "texts.jsonl").read_text(encoding="ascii").splitlines()
    return [(k, f, p, t, 0, FAR) for k, f, p, t in map(json.loads, lines) if not left_out((k, f, p))]


def random_pair(rng: random.Random, seeds: list[Pair]) -> Pair:
    a = rng.choice(seeds)
    kind, flags, pattern = random_case(rng, [a[:3], rng.choice(seeds)[:3]])
    letters = [c for c in pattern if c.isalnum()] + list(a[3][:20]) + list("ab \n")
    if kind == "s":
        letters += rng.choice([[], ["\u00e9", "\u212a", "\u0130", "\u017f", "\u3042", "\U00010400", "\U00010428", "\udc80"]])
    text = "".join(rng.choice(letters) for _ in range(rng.randrange(14)))
    if rng.random() < 0.3:
        i = rng.randrange(len(text) + 1)
        text = text[:i] + a[3][:20] + text[i:]
    if kind == "b":
        text = "".join(c for c in text if ord(c) < 256)
    pos, endpos = 0, FAR
    if rng.random() < 0.2:
        pos, endpos = rng.randrange(6), rng.randrange(20)
    return (kind, flags, pattern, text, pos, endpos)


def test_match(command: list[str], count: int, seed: int) -> int:
    known = pairs()
    failed = compare_matches(command, known, "pairs of a pattern and a text")
    if count:
        rng = random.Random(seed)
        seeds = [p for p in known if 1 < len(p[2]) <= 40 and len(p[3]) <= 60]
        made = [p for p in (random_pair(rng, seeds) for _ in range(count)) if not left_out(p[:3]) and len(p[2]) <= 60]
        failed += compare_matches(command, made, f"random pairs (seed {seed})")
    return failed


# -- the module ------------------------------------------------------------------------------------

Call = tuple[str, int, str, str, str, int, int, int]   # kind, flags, pattern, text, repl, count, pos, endpos
REPLACEMENTS = ["-", r"\g<0>", r"[\1]", "", r"\n\\", r"\2\1", r"\g<n>x", "\\"]


def of_module(call: Call) -> str | None:
    """CPython's answer, as tests/re/module.py gives it; None of what takes too long."""
    if str(HERE) not in sys.path:
        sys.path.insert(0, str(HERE))
    module = importlib.import_module("module")
    old: object = None
    warnings.simplefilter("ignore")
    if hasattr(signal, "SIGALRM"):
        def stop(*_: object) -> None:
            raise TooLong
        old = signal.signal(signal.SIGALRM, stop)
        signal.setitimer(signal.ITIMER_REAL, 0.3)
    try:
        return str(module.line(*call))
    except (ValueError, OverflowError, RecursionError, TooLong):   # (flags that contradict each other)
        return None
    finally:
        if old is not None:
            signal.setitimer(signal.ITIMER_REAL, 0)
            signal.signal(signal.SIGALRM, old)  # type: ignore[arg-type]


def module_lines(command: list[str], calls: list[Call]) -> list[str]:
    size = 40
    parts = [calls[i:i + size] for i in range(0, len(calls), size)]

    def ask(part: list[Call]) -> list[str]:
        args = [x for k, f, p, t, r, *ns in part for x in (k, str(f), chars(p), chars(t), chars(r), *map(str, ns))]
        return answers(command, args).split("\n")[:-1]
    with ThreadPoolExecutor(os.cpu_count()) as ex:
        lines = [line for part in ex.map(ask, parts) for line in part]
    if len(lines) != len(calls):
        sys.exit(f"{len(lines)} answers for {len(calls)} calls")
    return lines


def reduced_call(command: list[str], call: Call) -> Call:
    """The shortest pattern, text and replacement found that still give another answer."""
    changed = True
    while changed:
        changed = False
        for part in (2, 3, 4):
            size = max(1, len(str(call[part])) // 2)
            while size > 0:
                text = str(call[part])
                tries = [(*call[:part], text[:i] + text[i + size:], *call[part + 1:]) for i in range(0, len(text), size)]
                good = [(t, w) for t in tries if (w := of_module(t)) is not None and not left_out(t[:3])]  # type: ignore[arg-type]
                wrong = [t for (t, w), line in zip(good, module_lines(command, [t for t, _ in good])) if line != w]  # type: ignore[misc]
                if wrong:
                    call = min(wrong, key=lambda t: len(t[part]))  # type: ignore[assignment,arg-type]
                    changed = True
                else:
                    size //= 2
        for plain in ((*call[:5], 0, 0, FAR), (*call[:6], 0, FAR), (call[0], 0, *call[2:])):
            if plain != call and (w := of_module(plain)) is not None and module_lines(command, [plain]) != [w]:
                call = plain
                changed = True
    return call


def compare_calls(command: list[str], calls: list[Call], what: str) -> int:
    with ProcessPoolExecutor(os.cpu_count()) as ex:
        want = list(ex.map(of_module, calls, chunksize=100))
    good = [(c, w) for c, w in zip(calls, want) if w is not None]
    failed = 0
    for (call, w), line in zip(good, module_lines(command, [c for c, _ in good])):
        if line != w:
            failed += 1
            if failed <= 8:
                call = reduced_call(command, call)
                print(f"FAIL re of {call}")
                expected_parts, parts = str(of_module(call)).split("\t"), module_lines(command, [call])[0].split("\t")
                for a, b in itertools.zip_longest(expected_parts, parts):
                    if a != b:
                        print(f"    CPython:   {a}\n    Snakehead: {b}")
    print(f"what re gives for {len(good) - failed} of {len(good)} {what} is CPython's")
    return failed


def test_long(command: list[str]) -> int:
    """tests/re/long.py: texts of a megabyte through nested groups, on a stack of 1 MB."""
    def small_stack() -> None:
        import resource
        resource.setrlimit(resource.RLIMIT_STACK, (1 << 20, 1 << 20))
    want = subprocess.run([sys.executable, HERE / "long.py"], check=True, capture_output=True, text=True).stdout
    r = subprocess.run(command, capture_output=True, text=True, preexec_fn=None if sys.platform == "win32" else small_stack)
    if r.stdout != want:
        print(f"FAIL long.py ({r.returncode})\n--- CPython\n{want}--- Snakehead\n{r.stdout}{r.stderr[-500:]}")
        return 1
    print("long texts match as CPython's")
    return 0


def random_call(rng: random.Random, seeds: list[Pair]) -> Call:
    kind, flags, pattern, text, pos, endpos = random_pair(rng, seeds)
    repl = "".join(rng.choice([*REPLACEMENTS, "a", "\u00e9", r"\g<", ">", "1", r"\101", r"\x"]) for _ in range(rng.randrange(4)))
    if rng.random() < 0.05:
        pos, endpos = rng.randrange(-3, 3), rng.randrange(-3, 9)
    return (kind, flags, pattern, text, repl, rng.choice([0, 0, 0, 1, 2, -1]), pos, endpos)


def test_module(command: list[str], count: int, seed: int) -> int:
    lines = (HERE / "calls.jsonl").read_text(encoding="ascii").splitlines()
    calls: list[Call] = [tuple(json.loads(line)) for line in lines]
    known = pairs()
    calls += [(k, f, p, t, REPLACEMENTS[i % len(REPLACEMENTS)], i % 3, a, b) for i, (k, f, p, t, a, b) in enumerate(known)]
    failed = compare_calls(command, [c for c in calls if not left_out(c[:3])], "calls")
    if count:
        rng = random.Random(seed)
        seeds = [p for p in known if 1 < len(p[2]) <= 40 and len(p[3]) <= 60]
        made = [c for c in (random_call(rng, seeds) for _ in range(count)) if not left_out(c[:3]) and len(c[2]) <= 60]
        failed += compare_calls(command, made, f"random calls (seed {seed})")
    return failed


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--snakehead", default=str(ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"))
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
    failed += test_match(built(a, HERE / "match.py"), a.random, a.seed)
    failed += test_module(built(a, HERE / "module.py"), a.random // 2, a.seed)
    failed += test_long(built(a, HERE / "long.py"))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
