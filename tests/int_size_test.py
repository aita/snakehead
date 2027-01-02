# SPDX-License-Identifier: MIT
"""int of a fixed size (`snakehead build --int 64`, `--int 32`; docs/design/int-size.md): each operation on
values around the edges, computed when the program runs, folded by the compiler, and in place on a
local, against CPython's result modulo 2**N; and what cannot wrap (conversions, wide fixed widths,
hash()) against what SPEC.md 3.3 says of it. The programs of tests/int_size (`# int-size:` names their
sizes) hold values that fit, over spans, products and containers that would not: they print what CPython does.

    python tests/int_size_test.py [--cc clang] [--snakehead PATH] [--size 32]
"""
from __future__ import annotations

import argparse
import math
import os
import subprocess
import sys
import tempfile
from collections.abc import Callable
from pathlib import Path

from ffi_test import build_tiny

ROOT = Path(__file__).resolve().parent.parent

BINARY: dict[str, Callable[[int, int], int]] = {
    "+": lambda a, b: a + b, "-": lambda a, b: a - b, "*": lambda a, b: a * b,
    "//": lambda a, b: a // b, "%": lambda a, b: a % b,
    "&": lambda a, b: a & b, "|": lambda a, b: a | b, "^": lambda a, b: a ^ b,
}
CALLS: dict[str, Callable[[int], int]] = {
    "-a": lambda a: -a, "~a": lambda a: ~a, "abs(a)": abs, "a * a": lambda a: a * a, "a ** 3": lambda a: a**3,
    "divmod(a, 7)[0]": lambda a: a // 7, "divmod(a, -7)[1]": lambda a: a % -7, "round(a, -2)": lambda a: round(a, -2),
    "math.gcd(a, 12)": lambda a: math.gcd(a, 12), "(a << 3) & 1023": lambda a: (a << 3) & 1023,
    "pow(a, 5, 1009)": lambda a: pow(a, 5, 1009), "sum([a, a, 1])": lambda a: 2 * a + 1, "max(a, 3)": lambda a: max(a, 3),
    "int(str(a))": lambda a: a, "a.bit_length()": lambda a: a.bit_length(), "xs(a)[1]": lambda a: a + 1,
}


def wrap(v: int, bits: int) -> int:
    v &= (1 << bits) - 1
    return v - (1 << bits) if v >> (bits - 1) else v


def values(bits: int) -> list[int]:
    top = 1 << (bits - 1)
    return [0, 1, -1, 2, -3, 7, 100, -4096, 65535, 46341, -46341, top // 2, top // 3, -top // 2 - 1, top - 1, top - 2, -top, -top + 1]


def literal(v: int, bits: int) -> str:
    return f"(-{-v - 1} - 1)" if v == -(1 << (bits - 1)) else f"({v})"


def program(bits: int) -> tuple[str, list[str]]:
    vs = values(bits)
    out = ["import math", "", "", "def xs(a: int) -> list[int]:", "    return [a, a + 1]", ""]
    want: list[str] = []
    out += ["", f"VS: list[int] = [{', '.join(literal(v, bits) for v in vs)}]", ""]
    body: list[str] = []
    for op, f in BINARY.items():
        zero = op in ("//", "%")
        guard = "if b != 0" if zero else ""
        body.append(f"    print('{op}', [a {op} b for a in VS for b in VS {guard}])")
        rows = [wrap(f(a, b), bits) for a in vs for b in vs if b != 0 or not zero]
        want.append(f"{op} {rows}")
        # in place, on a local
        body += ["    acc: list[int] = []", "    for a in VS:", "        for b in VS:"]
        body += [f"            {'if b != 0:' if zero else 'if True:'}", "                t = a", f"                t {op}= b", "                acc.append(t)"]
        body.append(f"    print('{op}=', acc == [a {op} b for a in VS for b in VS {guard}])")
        want.append(f"{op}= True")
        # folded
        some = [(a, b) for a in vs for b in vs if b != 0 or not zero]
        folded = [f"{literal(a, bits)} {op} {literal(b, bits)}" for a, b in some]
        for k in range(0, len(folded), 40):
            body.append(f"    print([{', '.join(folded[k:k + 40])}])")
            want.append(str([wrap(f(a, b), bits) for a, b in some[k:k + 40]]))
    counts = [0, 1, 5, bits - 2, bits - 1, bits, bits + 1, 100]
    for op, g in (("<<", lambda a, n: a << n), (">>", lambda a, n: a >> n)):
        body.append(f"    print([a {op} n for a in VS for n in {counts}])")
        want.append(str([wrap(g(a, n), bits) for a in vs for n in counts]))
        for n in counts:
            body.append(f"    print([{', '.join(f'{literal(a, bits)} {op} {n}' for a in vs)}])")
            want.append(str([wrap(g(a, n), bits) for a in vs]))
    for text, h in CALLS.items():
        body.append(f"    print([{text} for a in VS])")
        want.append(str([wrap(h(a), bits) for a in vs]))
    body.append("    print([a < b for a in VS for b in VS], [a == b for a in VS for b in VS])")
    want.append(f"{[a < b for a in vs for b in vs]} {[a == b for a in vs for b in vs]}")
    body.append("    print([a / b for a in VS for b in VS if b != 0], [float(a) for a in VS])")
    want.append(f"{[a / b for a in vs for b in vs if b != 0]} {[float(a) for a in vs]}")
    body.append("    print([f'{a:x} {a:,} {a:>15}' for a in VS], {a: a for a in VS} == {a: a for a in sorted(VS)})")
    want.append(f"{[f'{a:x} {a:,} {a:>15}' for a in vs]} True")
    # range() at the edges: no step wraps
    top = 1 << (bits - 1)
    for lo, hi, step in [(top - 10, top - 1, 3), (top - 5, top - 1, 1), (-top + 9, -top, -4), (-top, -top + 3, 1), (top - 1, top - 9, -3)]:
        body.append(f"    print([i for i in range({literal(lo, bits)}, {literal(hi, bits)}, {step})])")
        want.append(str(list(range(lo, hi, step))))
        body += [f"    lo, hi = VS[0] + {literal(lo, bits)}, VS[0] + {literal(hi, bits)}", "    seen: list[int] = []", f"    for i in range(lo, hi, {step}):", "        seen.append(i)",
                 "    print(seen, [i for i in reversed(range(lo, hi, " + str(step) + "))])"]
        want.append(f"{list(range(lo, hi, step))} {list(reversed(range(lo, hi, step)))}")
    return "\n".join(out + ["", "def main() -> None:"] + body + ["", "", 'if __name__ == "__main__":', "    main()", ""]), want


# with 32 bits: conversions that do not fit, wider widths, hash() as CPython's on a 32-bit machine
NARROW = '''import math

from snakehead.types import i32, i64, u8, u16, u32, u64


class Point:
    def __init__(self, x: int) -> None:
        self.x = x

    def __hash__(self) -> int:
        return hash((self.x, "p"))

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Point) and other.x == self.x


def text(s: str) -> str:
    try:
        return str(int(s))
    except ValueError as e:
        return str(e)


def main() -> None:
    a, b, c = i64(5000000000), u32(0xFFFFFFFF), u64(2**31 - 1)
    print(a, b, c, a * 3, b + 1, str(a), repr(b), f"{a} {b:x} {a:,} {-a:>13}")
    print(a > 5, a == 5, b == -1, b > 2147483647, i64(-5) < b, a / 2, 7 / a, b / 5, float(a), float(b))
    print(i64(2) ** 1, a // 7, a % 1000, a >> 4, a << 1, a & 0xFF, ~a, i32(b), u8(a), u16(b))
    print([a, i64(1)], (a, b), {b: 1}, [a, a] == [a, a], bool(a), max(a, i64(3)), int(c), int(i64(-7)))
    for x in [i64(1), a]:
        try:
            print(int(x))
        except OverflowError as e:
            print("OverflowError", e)
    print(text("2147483647"), text("-2147483648"), text("2147483648"), int("7f", 16))
    print(hash(2147483646), hash(2147483647), hash(-1), hash(-2147483647), hash(True), hash(1.5), hash(0.1), hash(2.0**40), hash(a), hash(b))
    print(len({Point(1), Point(1), Point(2)}), Point(3) in {Point(3): 1}, {(1, "a"): 5}[(1, "a")], hash((1, 2)) == hash((1, 2)))
    print(round(1.5e9), int(-2.1e9), int(2147483647.9), int(-2147483648.9), i64(math.floor(2.5e12)), i64(int(-2.5e12)))


main()
'''


def hash32(v: float) -> int:
    """hash() of a number on a 32-bit machine, by its definition: its exact value modulo 2**31 - 1"""
    p = 2**31 - 1
    n, d = v.as_integer_ratio()
    h = abs(n) * pow(d, p - 2, p) % p
    h = -h if n < 0 else h
    return -2 if h == -1 else h


def narrow_wants() -> list[str]:
    a, b = 5000000000, 0xFFFFFFFF
    too_big = "int() result does not fit in 32 bits (Snakehead's int is 32-bit here, SPEC.md 8.1): '2147483648'"
    numbers: list[float] = [2147483646, 2147483647, -1, -2147483647, 1, 1.5, 0.1, 2.0**40, a, b]
    return [
        f"{a} {b} 2147483647 {a * 3} 0 {a} {b} {a} {b:x} {a:,} {-a:>13}",
        f"True False False True True {a / 2} {7 / a} {b / 5} {float(a)} {float(b)}",
        f"2 {a // 7} {a % 1000} {a >> 4} {a << 1} {a & 0xFF} {~a} -1 {a & 0xFF} 65535",
        f"[{a}, 1] ({a}, {b}) {{{b}: 1}} True True {a} 2147483647 -7",
        "1", "OverflowError a value past 32 bits does not fit in an int",
        f"2147483647 -2147483648 {too_big} 127",
        " ".join(str(hash32(v)) for v in numbers),
        "2 True 5 True",
        "1500000000 -2100000000 2147483647 -2147483648 2500000000000 -2500000000000",
    ]


# with 32 bits: what is an OverflowError the program can catch
CAUGHT = '''import math
import random


def main() -> None:
    for x in (3e9, -2147483648.0):
        for k in range(4):
            try:
                print(int(x) if k == 0 else math.floor(x) if k == 1 else math.ceil(x) if k == 2 else round(x))
            except OverflowError:
                print("past")
    for bits in (31, 32, 33):
        try:
            print(random.getrandbits(bits) >= 0)
        except OverflowError as e:
            print(e)


main()
'''
CAUGHT_WANT = ["past"] * 4 + ["-2147483648"] * 4 + ["True"] + [f"getrandbits({k}): an int holds 31 random bits" for k in (32, 33)]

# with 64 bits: a timedelta past 2**63 microseconds, which CPython holds, is an error and not what wraps
LIMITS = '''from datetime import timedelta


def main() -> None:
    for k in range(5):
        try:
            print(timedelta(days=999999999) if k == 0 else timedelta(days=100000000) * 2 if k == 1 else timedelta(days=100000000) * 1.5 if k == 2
                  else timedelta(days=100000000) + timedelta(days=100000000) if k == 3 else -timedelta.max)
        except OverflowError:
            print("past")


main()
'''
RATIONALS = '''# snakehead: mode=python
from fractions import Fraction


def main():
    for f in (lambda: Fraction(1, 3) ** 50, lambda: Fraction(1e-10), lambda: Fraction("1e30"), lambda: [Fraction(0.1)][0] < [Fraction(0.3)][0],
              lambda: Fraction(1, 2**40) * Fraction(1, 2**40), lambda: Fraction(1, 2**40 + 1) + Fraction(1, 2**40), lambda: Fraction(1, 3) + Fraction(1, 6)):
        try:
            print(f())
        except OverflowError:
            print("past")


main()
'''
LIMITS_WANT = ["past"] * 4 + ["-106481481 days, 0:00:00.000001"]

# a divisor that is a constant the int's bits wrap to 0 (2**64, 2**32): an error where it is, not one the compiler
# takes for a number other than 0
WRAPPED_DIVISOR = '''def mod(x: int) -> int:
    y = x % 2**64
    print("not reached")
    return y


def quotient(x: float) -> float:
    return x / float(2**64)


def main() -> None:
    for k in range(3):
        try:
            print(mod(5) if k == 0 else 5 // 2**64 if k == 1 else quotient(2.0))
        except ZeroDivisionError as e:
            print(e)


main()
'''
WRAPPED_NORAISE = "from snakehead.pragma import noraise\n\n\n@noraise\ndef f(x: int) -> int:\n    return x % 2**64\n\n\nprint(f(5))\n"

# a host's std::optional<std::int64_t> that an int of 32 bits does not hold: an error, not its low bits
HOST = {
    "wide.hpp": """#pragma once
#include <cstdint>
#include <optional>
namespace wide {
inline std::optional<std::int64_t> twice(std::int64_t n) noexcept { return n < 0 ? std::nullopt : std::optional<std::int64_t>(n * 2); }
}
""",
    "snakehead.toml": '[host]\nstubs = ["wide.stubgen.py"]\n',
    "wide.pyi": '''from typing import Final

from snakehead.pragma import cpp

__cpp_header__: Final = "wide.hpp"


@cpp("wide::twice")
def twice(n: int) -> int | None: ...
''',
    "wide.stubgen.py": 'from snakehead.stubs import stubgen\nstubgen(header="wide.hpp", namespace="wide", output="wide.pyi", module="wide")\n',
    "wide_use.py": "from wide import twice\n\n\ndef main() -> None:\n    print(twice(5), twice(-1))\n    print(twice(2000000000))\n\n\nmain()\n",
}

# what a program of 32-bit ints is refused, and why
REFUSED = [
    ("x = 2147483648\n", "integer literal beyond 32 bits"),
    ("import time\nprint(time.time_ns())\n", "use time.time()"),
    ("import datetime\nprint(datetime.timedelta(days=1))\n", "the standard module datetime needs ints past 32 bits"),
    ("import statistics\nprint(statistics.mean([1.5]))\n", "import of statistics: it needs ints of any size"),
    ("import ipaddress\nprint(ipaddress.ip_address(\"1.2.3.4\"))\n", "import of ipaddress: it needs ints of any size"),
    ("from enum import IntFlag, auto\nclass F(IntFlag):\n    A = 1073741824\n    B = auto()\n", "auto() passes the 32 bits"),
    ("from enum import IntEnum, auto\nclass E(IntEnum):\n    A = 2147483647\n    B = auto()\n", "auto() passes the 32 bits"),
    ("from enum import Flag\nclass F(Flag):\n    A = 4294967296\n", "the Enum member A is past the 32 bits of an int"),
    ("from enum import IntEnum\nclass E(IntEnum):\n    A = 2147483648\n", "the Enum member A is past the 32 bits of an int"),
    ("from typing import Literal\nx: Literal[4294967296] = 4294967296\n", "beyond 32 bits"),
]


def linked(cc: str, tmp: Path) -> str | None:
    """An object compiled for another size than the runtime does not link (int.hpp's name of the size); None
    where that is so. The runtime here is its name alone."""
    names = {0: "snakehead_int_is_of_any_size", 64: "snakehead_int_has_64_bits", 32: "snakehead_int_has_32_bits"}
    compiler = {"clang": "clang++", "gcc": "g++"}.get(cc)
    if compiler is None:
        return None
    (tmp / "host.cpp").write_text('#include "snakehead/snakehead.hpp"\nint main() { return 0; }\n', encoding="utf-8")
    for bits, name in names.items():
        (tmp / f"runtime{bits}.cpp").write_text(f'extern "C" const char {name} = 0;\n', encoding="utf-8")
        cmd = [compiler, "-std=c++20", "-fno-exceptions", "-fno-rtti", "-DSNAKEHEAD_NO_MODULES", f"-DSNAKEHEAD_INT_BITS={bits}",
               f"-I{ROOT / 'runtime' / 'include'}", "-c", str(tmp / "host.cpp"), "-o", str(tmp / f"host{bits}.o")]
        subprocess.run(cmd, check=True, capture_output=True)
    for host, name in names.items():
        for runtime in names:
            r = subprocess.run([compiler, str(tmp / f"host{host}.o"), str(tmp / f"runtime{runtime}.cpp"), "-Wl,--gc-sections", "-o", str(tmp / "linked")],
                               capture_output=True, text=True)
            if (name in r.stderr) != (host != runtime):
                return f"a host of {host} bits with a runtime of {runtime} (0: any size): {r.stderr[-600:]}"
    return None


# every standard module of stdlib/ is checked with an int of 64 bits, as int = "native" builds it on a 64-bit target: none
# holds a literal past them, but for these, which need ints of any size and are refused (docs/stdlib.md)
NEED_BIG = {"decimal", "ipaddress", "statistics"}
# and these are no modules a program may import by that name, with any int
NOT_IMPORTED = {"concurrent", "concurrent.futures.thread"}


def standard_modules() -> list[str]:
    """The names a program imports: stdlib/'s files and packages that are not the compiler's own (_x, snakehead_x, nofiles)."""
    names = []
    for f in sorted((ROOT / "stdlib").rglob("*.py")):
        parts = [p for p in f.relative_to(ROOT / "stdlib").with_suffix("").parts if p != "__init__"]
        if parts[0] != "nofiles" and ".".join(parts) not in NOT_IMPORTED and not any(p.startswith(("_", "snakehead_")) for p in parts):
            names.append(".".join(parts))
    return names


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--snakehead", default=str(ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"))
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--size", action="append", type=int, choices=[64, 32])
    a = ap.parse_args()
    failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        def check(name: str, text: str, want: list[str], *options: str) -> None:
            nonlocal failed
            src = Path(tmp) / f"{name}.py"
            src.write_text(text, encoding="utf-8")
            cmd = [a.snakehead, "run", "--native", str(src), "--cc", a.cc, "--build-dir", str(Path(tmp) / "build"), '--config=lints.cpython-diff="off"', *options]
            r = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8")
            got = r.stdout.splitlines()
            bad = [(i, w, g) for i, (w, g) in enumerate(zip(want, got + ["(nothing)"] * len(want))) if w != g]
            if r.returncode != 0 or bad or len(got) != len(want):
                failed += 1
                print(f"FAIL {name}: {len(bad)} of {len(want)} lines differ, status {r.returncode}")
                for i, w, g in bad[:3]:
                    print(f"  line {i + 1}\n    want {w[:300]}\n    got  {g[:300]}")
                print("\n".join(line for line in r.stderr.splitlines() if "warning" not in line and "hint" not in line)[-1500:])
            else:
                print(f"ok   {name}: {len(want)} lines")

        for bits in a.size or [64, 32]:
            text, want = program(bits)
            check(f"arithmetic_{bits}", text, want, f"--config=build.int={bits}")
            for f in sorted((ROOT / "tests" / "int_size").glob("*.py")):
                text = f.read_text(encoding="utf-8")
                sizes = next(line for line in text.splitlines() if line.startswith("# int-size: ")).split()[2:]
                if str(bits) in sizes:
                    oracle = subprocess.run([sys.executable, str(f)], capture_output=True, text=True, check=True, encoding="utf-8",
                                            env={**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat"), "PYTHONIOENCODING": "utf-8"})
                    check(f"{f.stem}_{bits}", text, oracle.stdout.splitlines(), f"--config=build.int={bits}")
            check(f"wrapped_divisor_{bits}", WRAPPED_DIVISOR.replace("64", str(bits)), ["division by zero"] * 3, f"--config=build.int={bits}")
            src = Path(tmp) / "wrapped_noraise.py"
            src.write_text(WRAPPED_NORAISE.replace("64", str(bits)), encoding="utf-8")
            r = subprocess.run([a.snakehead, "check", str(src), f"--config=build.int={bits}", "-X", "no-ast-compare"], capture_output=True, text=True)
            if r.returncode == 0 or "claimed @noraise" not in r.stderr or "ZeroDivisionError" not in r.stderr:
                failed += 1
                print(f"FAIL wrapped_noraise_{bits}: not refused:\n{r.stderr}")
        if 64 in (a.size or [64]):
            check("limits", LIMITS, LIMITS_WANT, "--config=build.int=64")
            for module in standard_modules():
                src = Path(tmp) / "imports.py"
                src.write_text(f"import {module}\n", encoding="utf-8")
                r = subprocess.run([a.snakehead, "check", str(src), "--config=build.int=64", "-X", "no-ast-compare"], capture_output=True, text=True)
                if (r.returncode != 0) != (module in NEED_BIG):
                    failed += 1
                    print(f"FAIL import {module} with --int 64: status {r.returncode}\n{r.stderr[-800:]}")
            check("rationals", RATIONALS, ["past"] * 6 + ["1/2"], "--config=build.int=64")
        if 32 in (a.size or [32]):
            check("narrow", NARROW, narrow_wants(), "--config=build.int=32")
            check("caught", CAUGHT, CAUGHT_WANT, "--config=build.int=32")
            for name, text in HOST.items():
                (Path(tmp) / "host" / name).parent.mkdir(exist_ok=True)
                (Path(tmp) / "host" / name).write_text(text, encoding="utf-8")
            r = subprocess.run([a.snakehead, "run", "--native", str(Path(tmp) / "host" / "wide_use.py"), "--cc", a.cc, "--build-dir", str(Path(tmp) / "build"), "--config=build.int=32"],
                               capture_output=True, text=True, encoding="utf-8")
            if r.returncode != 1 or r.stdout != "10 None\n" or "OverflowError" not in r.stderr:
                failed += 1
                print(f"FAIL a host's optional: status {r.returncode}\n{r.stdout}{r.stderr[-1500:]}")
            # C calls the program with an unsigned long long of 2**63: reported as cffi reports a callback's error
            why = build_tiny()   # (the library it calls)
            if why is not None:
                failed += 1
                print(f"FAIL {why}")
            r = subprocess.run([a.snakehead, "run", "--native", "callbacks.py", "--cc", a.cc, "--build-dir", str(Path(tmp) / "build"), "--config=build.int=32"],
                               capture_output=True, text=True, encoding="utf-8", cwd=ROOT / "tests" / "ffi")
            if r.returncode != 0 or "cffi callback <function on_mix>" not in r.stderr or "OverflowError: a C value past 32 bits" not in r.stderr:
                failed += 1
                print(f"FAIL a callback's argument: status {r.returncode}\n{r.stderr[-1500:]}")
            for i, (text, why) in enumerate(REFUSED):
                src = Path(tmp) / f"refused_{i}.py"
                src.write_text(text, encoding="utf-8")
                r = subprocess.run([a.snakehead, "check", str(src), "--config=build.int=32", "-X", "no-ast-compare"], capture_output=True, text=True)
                if r.returncode == 0 or why not in r.stderr:
                    failed += 1
                    print(f"FAIL refused_{i}: not refused with {why!r}:\n{r.stderr}")
            print("ok   refusals" if failed == 0 else "")
        why = linked(a.cc, Path(tmp)) if sys.platform == "linux" else None
        failed += why is not None
        print(f"FAIL link: {why}" if why else "ok   link")
    print("ALL OK" if failed == 0 else f"{failed} failed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
