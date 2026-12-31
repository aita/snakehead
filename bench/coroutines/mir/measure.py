# SPDX-License-Identifier: MIT
"""The pass beside Binaryen's asyncify and the engine's own stack switching (JSPI): code size and time.

    python3.14 measure.py WASM_OPT [NODE]     # wasm-opt: npm i binaryen; a node with WebAssembly.Suspending
"""

import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
BACKEND = HERE.parents[2] / "backend"
sys.path[:0] = [str(HERE), str(BACKEND), str(BACKEND / "bench")]

from snkbe.cgen import write_c
from snkbe.ext import full_table
from snkbe.ir import Module
from snkbe.parser import parse
from snkbe.verify import verify
from snkbe.wasm.module import write_wasm
from stops import add_stops

RESUMES = ["rounds"]
JS = r"""
const fs = require("fs");
const best = (f, k = 7) => { let b = Infinity; for (let i = 0; i < k; i++) { const t = performance.now(); f(); b = Math.min(b, performance.now() - t); } return b; };
(async () => {
  for (const file of process.argv.slice(2)) {
    let heap = 1 << 19;
    const jspi = file.includes("jspi");
    let wake, given;
    const env = { alloc: (n) => { const at = heap; heap = (heap + n + 15) & ~15; return at; },
                  co_suspend: jspi ? new WebAssembly.Suspending((v) => new Promise((r) => { wake = r; given(v); })) : () => { throw new Error("no"); },
                  co_stopped: () => 0n, co_resume: () => 0n };
    const { exports: x } = new WebAssembly.Instance(new WebAssembly.Module(fs.readFileSync(file)), { env });
    x.set_stop(0);
    const out = [];
    x.fib(20); x.mixed(100000);
    out.push("fib(27) " + best(() => x.fib(27)).toFixed(2) + " ms", "mixed " + best(() => x.mixed(1000000)).toFixed(2) + " ms");
    const N = 200000;
    if (jspi) {
      const looped = WebAssembly.promising(x.looped);
      for (const d of [0, 20, 100]) {
        let turn = new Promise((r) => { given = r; });
        looped(1 << 30, d);
        await turn;
        let b = Infinity;
        for (let k = 0; k < 3; k++) {
          const t = performance.now();
          for (let i = 0; i < 20000; i++) { turn = new Promise((r) => { given = r; }); wake(1n); await turn; }
          b = Math.min(b, performance.now() - t);
        }
        out.push(`depth ${d}: ${(b / 20000 * 1e6).toFixed(0)} ns`);
      }
    } else if (x.rounds && !file.includes("plain")) {
      const n = file.includes("asyncify") ? 20000 : N;
      for (const d of [0, 20, 100]) out.push(`depth ${d}: ${(best(() => x.rounds(n, d), 5) / n * 1e6).toFixed(1)} ns`);
      if (x.area_used) out.push(`stopped at depth 100: ${x.area_used()} bytes`);
    }
    console.log(file.replace(/.*\//, "").padEnd(24), String(fs.statSync(file).size).padStart(6), "bytes ", out.join(", "));
  }
  process.exit(0);
})();
"""
NATIVE = r"""
#include <stdio.h>
#include <time.h>
#include <stdlib.h>
#include <stdint.h>
void *alloc(uint32_t n) { return malloc(n); }
void set_stop(uint32_t); uint64_t fib(uint32_t); double mixed(uint32_t); uint64_t rounds(uint32_t, uint32_t);
#ifdef PLAIN
uint64_t co_suspend(uint64_t v) { abort(); }
uint64_t co_stopped(void *p) { return 0; }
uint64_t co_resume(uint64_t v) { return 0; }
#endif
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e9 + t.tv_nsec; }
#define BEST(x, per) ({ double b = 1e30; for (int k = 0; k < 9; k++) { double t = now(); x; t = (now() - t) / (per); if (t < b) b = t; } b; })
int main(void)
{
    volatile double sink;
    set_stop(0);
    printf("fib(27) %.2f ms, mixed %.2f ms", BEST(sink = (double)fib(27), 1e6), BEST(sink = mixed(1000000), 1e6));
#ifndef PLAIN
    for (int d = 0; d <= 100; d += d ? 80 : 20) printf(", depth %d: %.1f ns", d, BEST(sink = (double)rounds(200000, d), 200000));
#endif
    printf("\n");
}
"""


def sh(*args: object) -> str:
    done = subprocess.run([str(a) for a in args], capture_output=True, text=True)
    if done.returncode != 0:
        sys.exit(f"{args[0]}: {done.stderr[:3000]}")
    return done.stdout


def made(stops: bool, wide: bool) -> Module:
    text = (HERE / "work.mir").read_text()
    if wide:
        text = text.replace("ptr<code>=32 ptr=32", "ptr<code>=64 ptr=64")
    table = full_table()
    m = parse(text, table)
    if stops:
        m = add_stops(m, table, RESUMES)
    verify(m, table)
    return m


def main() -> None:
    wasm_opt, node = sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else "node"
    from measure_stubs import STUBS

    table = full_table()
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        (t / "inc").mkdir()
        for name, text in STUBS.items():
            (t / "inc" / name).write_text(text)
        clang = ["clang", "--target=wasm32", "-O2", "-nostdlib", "-Wl,--no-entry", "-Wl,--allow-undefined", "-Wl,--initial-memory=4194304", "-mbulk-memory", "-w"]
        files = []
        for name, stops in (("plain", False), ("stops", True)):
            (t / f"mir-{name}.wasm").write_bytes(write_wasm(made(stops, False), table).data)
            (t / f"{name}.c").write_text(write_c(made(stops, False), table))
            exports = ["set_stop", "fib", "mixed", "looped", "rounds"]
            sh(*clang, "-I", t / "inc", *[f"-Wl,--export={e}" for e in exports], t / f"{name}.c", "-o", t / f"mir-c-{name}.wasm")
            files += [t / f"mir-{name}.wasm", t / f"mir-c-{name}.wasm"]
        sh(*clang, HERE / "work.c", "-o", t / "c-plain0.wasm")
        sh(*clang, "-DASYNCIFY", HERE / "work.c", "-o", t / "a.wasm")
        sh(wasm_opt, "-O2", "--all-features", t / "c-plain0.wasm", "-o", t / "c-plain.wasm")
        sh(wasm_opt, "-O2", "--all-features", "--asyncify", "--pass-arg=asyncify-imports@asyncify.*", "--pass-arg=asyncify-removelist@rounds",
           t / "a.wasm", "-o", t / "c-asyncify.wasm")  # fmt: skip
        (t / "c-jspi.wasm").write_bytes((t / "c-plain.wasm").read_bytes())
        files += [t / "c-plain.wasm", t / "c-asyncify.wasm", t / "c-jspi.wasm"]
        (t / "run.cjs").write_text(JS)
        print(sh(node, t / "run.cjs", *files), end="")
        (t / "native.c").write_text(NATIVE)
        for name, stops in (("plain", False), ("stops", True)):
            (t / f"{name}64.c").write_text(write_c(made(stops, True), table))
            sh("clang", "-O2", "-w", "-c", t / f"{name}64.c", "-o", t / f"{name}64.o")
            sh("clang", "-O2", "-w", *(["-DPLAIN"] if not stops else []), t / "native.c", t / f"{name}64.o", "-o", t / name)
            sizes = {ln.split()[-1]: int(ln.split()[1], 16) for ln in sh("nm", "-S", t / f"{name}64.o").splitlines() if len(ln.split()) == 4 and ln.split()[2] in "tT"}
            print(f"x86-64 {name}:", sh(t / name).strip())
            print("   ", ", ".join(f"{k} {v}" for k, v in sorted(sizes.items())))


main()
