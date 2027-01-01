# SPDX-License-Identifier: MIT
"""Weighs the backends: lines of source, bytes of WebAssembly, time of the kernels.

The kernels (kernels.mir) are written as WebAssembly directly; and as C, which clang compiles to
WebAssembly at three levels, and to native code. Each time is the best of five runs. Needs node
and clang with wasm-ld.

    python bench/measure.py
"""

from __future__ import annotations

import json
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent), str(HERE.parent / "tests")]

from gen import random_module
from harness import full_table
from snkbe.cfg import Cfg
from snkbe.cgen import COptions, write_c
from snkbe.parser import parse
from snkbe.passes import run_passes
from snkbe.printer import show_module
from snkbe.table import Table
from snkbe.verify import verify
from snkbe.wasm.module import Options, passes, write_wasm

RUNS = [
    ("fib", 32), ("sieve", 1048576), ("matmul", 200), ("checked", 20_000_000), ("states", 50_000_000),
]  # fmt: skip

STUBS: dict[str, str] = {
    "stdlib.h": "#include <stddef.h>\nstatic inline _Noreturn void abort(void) { __builtin_trap(); }\n",
    "string.h": "#include <stddef.h>\n#define memcpy __builtin_memcpy\n#define memset __builtin_memset\n"
    "#define memmove __builtin_memmove\n",
    "math.h": "#define NAN __builtin_nanf(\"\")\n#define INFINITY __builtin_inff()\n"
    "#define fabs __builtin_fabs\n#define fabsf __builtin_fabsf\n#define sqrt __builtin_sqrt\n"
    "#define sqrtf __builtin_sqrtf\n#define floor __builtin_floor\n#define floorf __builtin_floorf\n"
    "#define ceil __builtin_ceil\n#define ceilf __builtin_ceilf\n#define trunc __builtin_trunc\n"
    "#define truncf __builtin_truncf\n#define nearbyint __builtin_nearbyint\n"
    "#define nearbyintf __builtin_nearbyintf\n"
    "static inline double ldexp(double x, int n) { while (n-- > 0) x *= 2; return x; }\n",
}

TIMER = """
const fs = require("fs");
for (const file of process.argv.slice(2)) {
  const { exports } = new WebAssembly.Instance(new WebAssembly.Module(fs.readFileSync(file)));
  const out = {};
  for (const [name, n] of RUNS) {
    const arg = name === "checked" ? BigInt(n) : n;
    let best = Infinity, got;
    for (let i = 0; i < 5; i++) {
      const start = performance.now();
      got = exports[name](arg);
      best = Math.min(best, performance.now() - start);
    }
    out[name] = [best, String(got)];
  }
  console.log(JSON.stringify(out));
}
"""

# what clang calls for the 128-bit product it finds in the overflow test (compiler-rt's)
MULTI3 = """
typedef union { __int128 all; struct { uint64_t low; int64_t high; } s; } mir_wide;
__int128 __multi3(__int128 a, __int128 b) {
    mir_wide x, y, r;
    x.all = a;
    y.all = b;
    uint64_t al = x.s.low & 0xffffffffu, ah = x.s.low >> 32;
    uint64_t bl = y.s.low & 0xffffffffu, bh = y.s.low >> 32;
    uint64_t ll = al * bl, lh = al * bh, hl = ah * bl;
    uint64_t middle = (ll >> 32) + (lh & 0xffffffffu) + (hl & 0xffffffffu);
    r.s.low = (ll & 0xffffffffu) | middle << 32;
    r.s.high = (int64_t)(ah * bh + (lh >> 32) + (hl >> 32) + (middle >> 32)
        + x.s.low * (uint64_t)y.s.high + (uint64_t)x.s.high * y.s.low);
    return r.all;
}
"""

NATIVE = """
#include <stdio.h>
#include <time.h>
#define RUN(name, n, show) { double best = 1e9; for (int i = 0; i < 5; i++) { struct timespec a, b; \\
  clock_gettime(CLOCK_MONOTONIC, &a); volatile int64_t arg = n; volatile __typeof__(name(n)) r = name(arg); (void)r; \\
  clock_gettime(CLOCK_MONOTONIC, &b); double t = (b.tv_sec - a.tv_sec) * 1e3 + (b.tv_nsec - a.tv_nsec) / 1e6; \\
  if (t < best) best = t; } printf("%s %f\\n", #name, best); }
int main(void) {
"""


def clang_wasm(source: str, level: str, folder: Path, name: str) -> Path:
    stubs = folder / "stubs"
    stubs.mkdir(exist_ok=True)
    for file in STUBS:
        (stubs / file).write_text(STUBS[file])
    c = folder / f"{name}.c"
    c.write_text(source)
    out = folder / f"{name}{level}.wasm"
    flags = ["--target=wasm32", "-nostdlib", "-mbulk-memory", "-mnontrapping-fptoint", "-msign-ext", "-fvisibility=default"]
    link = ["-Wl,--no-entry,--export-dynamic,--allow-undefined,-z,stack-size=65536"]
    subprocess.run(
        ["clang", *flags, "-isystem", str(stubs), "-std=c11", level, "-w", *link, "-o", str(out), str(c)],
        check=True,
    )
    return out


def code_size(data: bytes) -> int:
    """The bytes of the code section."""
    at = 8
    while at < len(data):
        kind = data[at]
        at += 1
        size = shift = 0
        while True:
            b = data[at]
            at += 1
            size |= (b & 0x7F) << shift
            shift += 7
            if b < 0x80:
                break
        if kind == 10:
            return size
        at += size
    return 0


def lines_of_source() -> None:
    print("lines of source (blank and comment lines left out)")
    total = 0
    for path in sorted((HERE.parent / "snkbe").rglob("*.py")):
        n = 0
        for line in path.read_text().splitlines():
            n += 1 if line.strip() and not line.strip().startswith("#") else 0
        total += n
        print(f"  {n:5} {path.relative_to(HERE.parent)}")
    print(f"  {total:5} in all")


def kernels(table: Table, folder: Path) -> None:
    text = (HERE / "kernels.mir").read_text()
    ours = folder / "ours.wasm"
    ours.write_bytes(write_wasm(parse(text, table), table, Options(names=False)).data)
    source = write_c(parse(text, table), table)
    files = [ours] + [clang_wasm(source + MULTI3, level, folder, "k") for level in ["-O0", "-Os", "-O2"]]
    script = folder / "timer.cjs"
    script.write_text(TIMER.replace("RUNS", json.dumps(RUNS)))
    done = subprocess.run(["node", str(script), *map(str, files)], stdout=subprocess.PIPE, text=True, check=True)
    rows = [json.loads(line) for line in done.stdout.splitlines()]
    wide = write_c(parse("#![layout(code = 64, ptr = 64)]\n" + text, table), table)
    calls = "".join([f"RUN({name}, {n}, 0)\n" for name, n in RUNS])
    (folder / "n.c").write_text(wide + NATIVE + calls + "}\n")
    native: list[dict[str, float]] = []
    for level in ["-O0", "-O2"]:
        exe = folder / f"n{level}"
        subprocess.run(["clang", "-std=gnu11", "-w", level, "-o", str(exe), str(folder / "n.c"), "-lm"], check=True)
        out = subprocess.run([str(exe)], capture_output=True, text=True, check=True).stdout
        native.append({x.split()[0]: float(x.split()[1]) for x in out.splitlines()})
    print("kernels, ms: direct | C by clang to wasm -O0, -Os, -O2 | C by clang native -O0, -O2")
    for name, _ in RUNS:
        assert len({row[name][1] for row in rows}) == 1, name
        times = [row[name][0] for row in rows] + [n[name] for n in native]
        print(f"  {name:8} " + "  ".join([f"{t:8.1f}" for t in times]))
    print("  code section, bytes: " + ", ".join([str(code_size(f.read_bytes())) for f in files]))


def random_sizes(table: Table, folder: Path) -> None:
    """The code of random programs, whose shape no one chose."""
    sizes = [0, 0, 0, 0]
    odd = functions = 0
    for seed in range(60):
        m = random_module(seed)
        for f in m.functions:
            if f.blocks:
                functions += 1
                odd += 1 if Cfg(f).irreducible_edge() else 0
        text = show_module(m, table)
        sizes[0] += code_size(write_wasm(parse(text, table), table).data)
        source = write_c(parse(text, table), table, COptions(prefix="x_"))
        for i, level in enumerate(["-O0", "-Os", "-O2"]):
            sizes[i + 1] += code_size(clang_wasm(source, level, folder, "r").read_bytes())
    print(f"60 random programs, {functions} functions, {odd} of them with a loop entered twice")
    print("  code section, bytes: direct, then C by clang at -O0, -Os, -O2: " + ", ".join(map(str, sizes)))


def speed(table: Table) -> None:
    """How fast the library is under CPython, in instructions of MIR a second."""
    texts = [show_module(random_module(seed), table) for seed in range(40)]
    count = 0
    spent: dict[str, float] = {}

    def timed(name: str, start: float) -> None:
        spent[name] = spent.get(name, 0.0) + time.perf_counter() - start

    for text in texts:
        t = time.perf_counter()
        m = parse(text, table)
        timed("parse", t)
        count += sum(len(b.insts) for f in m.functions for b in f.blocks)
        t = time.perf_counter()
        verify(m, table)
        timed("verify", t)
        t = time.perf_counter()
        show_module(m, table)
        timed("print", t)
        t = time.perf_counter()
        run_passes(m, table, passes())
        timed("passes (with one verify)", t)
        t = time.perf_counter()
        write_wasm(m, table)
        timed("passes again and wasm", t)
        t = time.perf_counter()
        write_c(parse(text, table), table)
        timed("parse and C", t)
    print(f"under CPython, {count} instructions:")
    for name in spent:
        print(f"  {name:26} {count / spent[name]:10.0f} instructions a second")


def main() -> None:
    table = full_table()
    lines_of_source()
    with tempfile.TemporaryDirectory() as tmp:
        kernels(table, Path(tmp))
        random_sizes(table, Path(tmp))
    speed(table)


if __name__ == "__main__":
    main()
