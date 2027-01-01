# SPDX-License-Identifier: MIT
"""Random reductions over list[Any] whose items are of one kind, or nearly: against CPython."""
import random, sys
R = random.Random(int(sys.argv[1])); N = int(sys.argv[2])
out = ["# snakehead: mode=python", "from typing import Any", "", ""]
VARS = ["t", "u"]
def ex(d, names):
    k = R.random()
    if d == 0 or k < .35: return R.choice(names)
    if k < .5: return R.choice(["1", "2", "3", "7", "0.5", "-1", "0", "10"])
    if k < .9: return f"({ex(d-1,names)} {R.choice(['+','-','*','+','-','*','%','//','&','/'])} {ex(d-1,names)})"
    return f"{R.choice(['min','max'])}({ex(d-1,names)}, {ex(d-1,names)})"
def body(ind, names, d):
    L = []
    for _ in range(R.randint(1, 3)):
        k = R.random(); v = R.choice(VARS)
        if k < .5: L.append(f"{ind}{v} {R.choice(['+=','-=','+=','*='])} {ex(1,names)}")
        elif k < .65: L.append(f"{ind}{v} = {ex(2,names)}")
        elif k < .75: L.append(f"{ind}y = {ex(1,names)}")
        elif k < .9 and d: L += [f"{ind}if {ex(1,names)} {R.choice(['<','>','==','!=','<=','>='])} {ex(1,names)}:"] + body(ind+"    ", names, d-1)
        elif k < .95: L += [f"{ind}if {ex(1,names)} > {ex(1,names)}:", ind+"    "+R.choice(["break","continue"])]
        else: L.append(f"{ind}n += 1")
    return L
for f in range(N):
    at = len(out)
    names = ["x", "x", "t", "u", "k"]
    out += [f"def f{f}(xs: list[Any], k: Any):", f"    t = {R.choice(['0','0','0.0','1','k'])}", "    u = 0", "    n = 0"]
    if R.random() < .5: out.append("    for x in xs:")
    else: out += ["    for i in range(len(xs)):", "        x = xs[i]"]; names.append("i")
    out += body("        ", names, 1)
    out.append("    return " + ("(t, u, n, y)" if R.random() < .3 and any("y =" in l for l in out[at:]) else "(t, u, n)"))
    out += ["", ""]
out.append("rows: list[list[Any]] = [[], [1, 2, 3, 4], [5, -3, 8, 2, 2, 90], [1.5, -2.5, 0.25], [0.0, -0.0], [1, 2, 2.5], [2.5, 1, 2], [2 ** 61, 2 ** 61, 1], [2 ** 40, 2 ** 40, -5], [2 ** 80, 1], [True, 2, 3], [1, True], [1, 2, None], ['a', 'b'], [1, 'a'], [float('inf'), 1.0], [float('nan'), 1.0], [1e300, 1e300]]")
out.append("fs = [" + ", ".join(f"f{f}" for f in range(N)) + "]")
out += ["for j in range(len(fs)):", "    for r in rows:", "        for k in [0, 3, 1.5, 2 ** 62, None, True]:", "            try:", "                print(j, repr(fs[j](r, k)))", "            except Exception as e:", "                print(j, type(e).__name__, e)"]
print("\n".join(out))
