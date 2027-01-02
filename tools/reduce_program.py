# SPDX-License-Identifier: MIT
"""Takes a program down, statement by statement, while CPython and the register VM (--mode=python) print different things and both end well.

    python tools/reduce_program.py PROGRAM.py OUT.py SNAKEHEAD SHVM

(a silent difference in a large program, as the smallest that still shows it)
"""
import ast, subprocess, sys, os
src, out, M, VM = sys.argv[1:5]
def run(cmd):
    try: r = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
    except subprocess.TimeoutExpired: return None
    return (r.returncode, r.stdout)
n = 0
def bad(tree):
    global n; n += 1
    try: text = ast.unparse(tree)
    except Exception: return False
    open(out, "w").write(text + "\n")
    a = run([sys.executable, out])
    if not a or a[0]: return False
    if run([M, "build", "--mode=python", "--vm", out, "-o", out + ".shbc"])[0]: return False
    b = run([VM, out + ".shbc"])
    return b is not None and b[0] == 0 and b[1] != a[1]
tree = ast.parse(open(src).read())
assert bad(tree)
changed = True
while changed:
    changed = False
    bodies = [(x, f) for x in ast.walk(tree) for f in ("body", "orelse", "handlers", "finalbody", "decorator_list", "args", "elts") if isinstance(getattr(x, f, None), list)]
    for x, f in bodies:
        i = len(getattr(x, f)) - 1
        while i >= 0:
            l = getattr(x, f)
            if i < len(l):
                old = l[:]; del l[i]
                if (f == "body" and not l): l.append(ast.Pass())
                if (len(old) == 1 and isinstance(old[0], ast.Pass)) or not bad(tree): l[:] = old
                else: changed = True
            i -= 1
bad(tree); print(n); print(open(out).read())
