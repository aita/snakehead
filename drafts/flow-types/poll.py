"""Members that a shared container spreads: in a name's set without contexts, not in it with contexts (depth 2)."""
import sys, os, ast
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import flow3
d = '.'
def files(start):
    seen = []; todo = [start]
    while todo:
        f = todo.pop()
        if f in seen or not os.path.exists(os.path.join(d, f)): continue
        seen.append(f)
        for n in ast.walk(ast.parse(open(os.path.join(d, f)).read())):
            if isinstance(n, ast.ImportFrom): todo.append(n.module.replace('.', '/') + '.py')
    return seen
tot = [0] * 6
for name, inner in [a.split(':') for a in sys.argv[1:]]:
    fs = files(name.lower() + '.py'); e = f'{name}().inner_benchmark_loop({inner})'
    a = flow3.names(flow3.solve(fs, e, True, 0)); b = flow3.names(flow3.solve(fs, e, True, 2))
    som = lambda k: (k[0] == 'f' and flow3 and False) 
    fw = fm = nw = nm = 0; ex = []
    for k, s in a.items():
        extra = {t for t in s - b.get(k, set()) if t[0] != 'list' and t[0] != 'tuple'}
        if extra:
            nw += 1; nm += len(extra)
            if k[0] == 'f': fw += 1; fm += len(extra); ex.append((k[1] + '.' + k[2], sorted(t[1] if t[0] == 'obj' else str(t) for t in extra)))
    print(f'{name}: fields {sum(1 for k in a if k[0] == "f")}, with wrong members {fw} ({fm} members); all names {len(a)}, with wrong members {nw} ({nm})')
    for x in ex[:3]: print('     e.g.', x[0], x[1][:5])
