# SPDX-License-Identifier: MIT
"""Times of dynamic code: bench/vm_jit/anys.py's functions as MIR through C, in the general and in the guarded form,
and the same by the VM with its JIT. The fastest of some runs, milliseconds.

    python bench/anys.py SHVM
"""

from __future__ import annotations

import re
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent), str(HERE.parent / "tests")]

import any_test
from py_runtime import load_image
from py_test import COMPILER, ROOT, passes
from snkbe.cgen import COptions, mangle, write_c
from snkbe.passes import run_passes
from snkbe.table import core_table
from snkpy.front import T_ANY, translate
from snkpy.image import INT
from snkpy.ops import extend

K = 20
RUNS = [
    ("poly_int", "poly", f"({300000 * K}, 1, 7)"), ("poly_float", "poly", f"({300000 * K}, 0.5, 7)"),
    ("collatz", "collatz", f"(1, {5000 * K})"), ("total_mixed", "total", f"(MIXED, {300 * K}, 0)"),
    ("total_int", "total", f"(INTS, {300 * K}, 0)"), ("mandel", "mandel", f"({40 * K}, 40, 2.0, 100)"),
    ("turns", "turns", f"({300000 * K}, 0)"),
]  # fmt: skip

# lists and what is slow; what these programs do not need stops them
RUNTIME = """
#include <stdio.h>
#include <time.h>
typedef struct { int64_t kind; uint64_t *data; int64_t size, capacity; } list;
static uint64_t of_int(int64_t n) { return 0xffffull << 48 | ((uint64_t)n & 0xffffffffffffull); }
static uint64_t of_float(double x) { uint64_t n; memcpy(&n, &x, 8); return n + (1ull << 49); }
static uint64_t mixed(int all) {
    list *l = malloc(sizeof *l);
    l->kind = 100; l->size = l->capacity = 1000; l->data = malloc(8000);
    for (int j = 0; j < 1000; j++) l->data[j] = all || j % 3 ? of_int(j) : of_float(j * 0.5);
    return (uint64_t)l;
}
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }
static void show(uint64_t w) {
    if (w >> 48 == 0xffff) printf("%ld", (long)((int64_t)(w << 16) >> 16));
    else { double x; w -= 1ull << 49; memcpy(&x, &w, 8); printf("%.17g", x); }
}
"""
BODIES = {
    "snk_dyn": "if (a0 != 38) abort(); list *l = (list *)a1; int64_t i = (int64_t)(a2 << 16) >> 16;"
    " if (i < 0 || i >= l->size) abort(); r.r0 = l->data[i]; r.r1 = 0;",
    "snk_dyn_len": "r.r0 = 2 * ((list *)a0)->size; r.r1 = 0;",
    "snk_dyn_builtin": "r = 0;",
}


def runtime(c: str) -> str:
    """Bodies for the functions that the C declares."""
    out: list[str] = []
    for line in dict.fromkeys(re.findall(r"^extern .*?\bsnk_\w+\(.*\);$|^\w[\w ]*\bsnk_\w+\(.*\);$", c, flags=re.M)):
        head = line.removeprefix("extern ").rstrip(";")
        gives, name, params = re.fullmatch(r"(.*?)\b(snk_\w+)\((.*)\)", head).groups()  # type: ignore[union-attr]
        types = [p.strip() for p in params.split(",")] if params != "void" else []
        named = ", ".join(f"{re.sub(r' ?[a-z_]+[0-9]*$', '', t) if len(t.split()) > 1 else t} a{i}" for i, t in enumerate(types))
        body = f"{gives.strip()} r; {BODIES[name]} return r;" if name in BODIES else "abort();"
        out.append(f"{gives}{name}({named or 'void'}) {{ {body} }}")
    return "\n".join(out)


def main() -> None:
    table = core_table()
    extend(table)
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        data, _ = any_test.make_image(COMPILER, folder)
        image = load_image(data)
        rows: dict[str, list[str]] = {}
        results: dict[str, list[str]] = {}
        for label, name, call in RUNS:
            seen, _ = any_test.recorded(image, table, name)
            args = list(eval(call, {"MIXED": [0], "INTS": [0]}))
            link = any_test.find(image, name, args)
            f = image.functions[link]
            words: list[str] = []
            for i, x in enumerate(args):
                boxed = image.types[f.params[i]] == T_ANY
                if isinstance(x, list):
                    words.append(f"mixed({int('INTS' in call)})")
                elif isinstance(x, int):
                    words.append(f"of_int({x})" if boxed else str(2 * x))
                else:
                    words.append(f"of_float({x})" if boxed else repr(x))
            t = image.types[f.result]
            show = "show(r.r0);" if t == T_ANY else 'printf("%ld", (long)((int64_t)r.r0 >> 1));' if t == [INT] else 'printf("%.17g", r.r0);'
            for guarded in [False, True]:
                m = translate(image, table, [link], guarded, seen=seen)
                run_passes(m, table, passes({}, [0.0]))
                c = write_c(m, table, COptions(prefix="x_"))
                loop = (
                    f"int main(void) {{ double best = 1e9; for (int i = 0; i < 9; i++) {{ double a = now(); __auto_type r = "
                    f"x_{mangle(link)}({', '.join(words)}); a = now() - a; if (a < best) best = a; if (i == 8) {{ {show} }} }}"
                    ' printf(" %.1f\\n", best); }'
                )
                (folder / "a.c").write_text(c + RUNTIME + runtime(c) + "\n" + loop)
                cc = ["clang", "-O2", "-w", "-ffp-contract=off", str(folder / "a.c"), "-o", str(folder / "a"), "-lm"]
                subprocess.run(cc, check=True)
                got = subprocess.run([folder / "a"], capture_output=True, text=True, check=True).stdout.split()
                rows.setdefault(label, []).append(got[1])
                results.setdefault(label, []).append(got[0])
        image_path = folder / "anys.shbc"
        subprocess.run([COMPILER, "build", "--vm", ROOT / "bench/vm_jit/anys.py", "-o", image_path], check=True, capture_output=True)
        times: dict[str, float] = {}
        for _ in range(7):
            done = subprocess.run([sys.argv[1], image_path, str(K)], capture_output=True, text=True, check=True)
            for part, s in re.findall(r"part (\w+): ([\d.]+) s", done.stderr):
                times[part] = min(times.get(part, 1e9), float(s) * 1e3)
    print(f"{'':12} {'VM + JIT':>9} {'general':>9} {'guarded':>9}")
    for label, _, _ in RUNS:
        a, b = results[label]
        if a != b:
            raise SystemExit(f"{label}: {a}, and guarded {b}")
        print(f"{label:12} {times[label]:9.1f} {rows[label][0]:>9} {rows[label][1]:>9}   {a}")


if __name__ == "__main__":
    main()
