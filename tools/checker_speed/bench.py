#!/usr/bin/env python3
"""bench.py [-n RUNS] [--list FILE] [--env K=V]... NAME=EXE ...: CPU seconds (user+sys, the least of RUNS, runs interleaved)
of each executable on each program of the list, the answers compared with the first one's. Peak memory in MB too."""
import argparse, os, resource, subprocess, sys, json
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ap = argparse.ArgumentParser()
ap.add_argument("-n", type=int, default=5); ap.add_argument("--list", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "slow45.txt"))
ap.add_argument("--json"); ap.add_argument("exes", nargs="+")
a = ap.parse_args()
progs = [l.split()[0] for l in open(a.list) if l.strip()]
exes = []
for e in a.exes:
    name, rest = e.split("=", 1)
    parts = rest.split(",")
    env = dict(p.split("=", 1) for p in parts[1:])
    exes.append((name, parts[0], env))
def timed(exe, env, prog):
    e = {**os.environ, "SNAKEHEAD_STDLIB": ROOT + "/stdlib", **env}
    r, w = os.pipe()
    pid = os.fork()
    if pid == 0:
        resource.setrlimit(resource.RLIMIT_STACK, (resource.RLIM_INFINITY, resource.RLIM_INFINITY))
        os.chdir(ROOT); os.dup2(w, 1); os.close(r)
        dn = os.open("/dev/null", os.O_WRONLY); os.dup2(dn, 2)
        os.execve(exe, [exe, prog], e)
    os.close(w)
    chunks = []
    while True:
        b = os.read(r, 1 << 20)
        if not b: break
        chunks.append(b)
    os.close(r)
    _, st, ru = os.wait4(pid, 0)
    return ru.ru_utime + ru.ru_stime, ru.ru_maxrss / 1024, b"".join(chunks), st
res = {n: {} for n, _, _ in exes}
bad = 0
for prog in progs:
    best = {n: (1e9, 0) for n, _, _ in exes}; outs = {}
    for i in range(a.n):
        for n, exe, env in exes:
            t, m, out, st = timed(exe, env, prog)
            outs[n] = (out, st)
            if t < best[n][0]: best[n] = (t, m)
    ref = outs[exes[0][0]]
    line = f"{os.path.basename(prog)[:34]:34s}"
    for n, _, _ in exes:
        same = outs[n] == ref
        bad += not same
        res[n][prog] = best[n]
        line += f" {best[n][0]:7.3f} {best[n][1]:5.0f}M {best[n][0]/best[exes[0][0]][0]:5.2f}{'' if same else ' DIFF'}"
    print(line, flush=True)
tot = {n: sum(v[0] for v in res[n].values()) for n in res}
base = exes[0][0]
print("TOTAL".ljust(34) + "".join(f" {tot[n]:7.3f}        {tot[n]/tot[base]:5.2f}" for n in tot))
import statistics
for n in list(res)[1:]:
    rs = sorted(res[n][p][0] / res[base][p][0] for p in progs)
    print(f"{n}: total {tot[n]/tot[base]:.3f}  median {statistics.median(rs):.3f}  worst {rs[-1]:.3f}  best {rs[0]:.3f}  over1.1: {sum(r > 1.1 for r in rs)}/{len(rs)}  differ: {bad}")
if a.json: json.dump(res, open(a.json, "w"))
