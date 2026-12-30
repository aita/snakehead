# SPDX-License-Identifier: MIT
"""Images and VMs against one another, by the programs' own times (docs/design/typed-bytecode.md).

    python bench/vm_jit/compare.py [--runs 9] [--scale 4] [--programs ranges,loops] NAME=SHVM:IMAGES:OPT ...

IMAGES: a directory with PROGRAM.shbc; OPT: SNAKEHEAD_VM_OPT's value, or off or kinds (SNAKEHEAD_VM_JIT's), or nothing. The first is what the others are held against; the
engines take turns. Prints the first's fastest time in ms, and the others' as a part of it.
"""
import argparse
import os
import re
import statistics
import subprocess
import sys

TIME = re.compile(r"^part (\w+): ([\d.]+) s$", re.M)
ap = argparse.ArgumentParser()
ap.add_argument("--runs", type=int, default=9)
ap.add_argument("--scale", default="4")
ap.add_argument("--programs", default="ranges,loops,loops_dyn,calls,calls_dyn")
ap.add_argument("--wrong", action="store_true", help="outputs may differ")
ap.add_argument("engines", nargs="+")
a = ap.parse_args()
engines = [(n, *rest.split(":")) for n, rest in (e.split("=", 1) for e in a.engines)]
times: dict[str, dict[str, list[float]]] = {}
for program in a.programs.split(","):
    want = None
    for _ in range(a.runs):
        for name, vm, images, opt in engines:
            env = {k: v for k, v in os.environ.items() if k != "SNAKEHEAD_VM_OPT"} | ({"SNAKEHEAD_VM_JIT": opt} if opt in ("off", "kinds") else {"SNAKEHEAD_VM_OPT": opt} if opt else {})
            r = subprocess.run([vm, f"{images}/{program}.shbc", a.scale], capture_output=True, text=True, env=env, timeout=120)
            if r.returncode != 0 or (want not in (None, r.stdout) and not a.wrong):
                sys.exit(f"{program}, {name}: exit {r.returncode}, {r.stderr[-300:]}")
            want = r.stdout
            for part, t in TIME.findall(r.stderr):
                times.setdefault(part, {}).setdefault(name, []).append(float(t) * 1000)
names = [e[0] for e in engines]
print("| part | " + names[0] + " ms | " + " | ".join(names[1:]) + " |\n" + "|---" * (len(names) + 1) + "|")
ratios: dict[str, list[float]] = {n: [] for n in names[1:]}
for part, t in times.items():
    base = min(t[names[0]])
    for n in names[1:]:
        ratios[n].append(min(t[n]) / base)
    print(f"| {part} | {base:.1f} | " + " | ".join(f"{ratios[n][-1]:.2f}" for n in names[1:]) + " |")
print("| geometric mean | | " + " | ".join(f"{statistics.geometric_mean(ratios[n]):.3f}" for n in names[1:]) + " |")
