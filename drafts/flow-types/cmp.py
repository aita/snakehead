"""usage: python cmp.py DIR NAME INNER   (NAME as the class: Richards)  -> one line of counts, and the recorded types outside a set"""
import sys, os, ast, subprocess, collections, re
import flow3 as flow2
d, name, inner = sys.argv[1], sys.argv[2], sys.argv[3]
PY = 'python3'
here = os.path.dirname(os.path.abspath(__file__))
def files(start):
    seen = []; todo = [start]
    while todo:
        f = todo.pop()
        if f in seen or not os.path.exists(os.path.join(d, f)): continue
        seen.append(f)
        for n in ast.walk(ast.parse(open(os.path.join(d, f)).read())):
            if isinstance(n, ast.ImportFrom): todo.append(n.module.replace('.', '/') + '.py')
    return [os.path.join(d, f) for f in seen]
fs = files(name.lower() + '.py')
depth = int(os.environ.get('DEPTH', '0'))
st = flow2.solve(fs, f'{name}().inner_benchmark_loop({inner})', '--no-narrow' not in sys.argv, depth)
NM = flow2.names(st)
cnt = collections.Counter(); kinds = collections.Counter()
for k, s in NM.items():
    if k[0] == 'r' and not s: continue      # it never returns
    c = flow2.classify(st, s); cnt[c] += 1
    if '-v' in sys.argv and c not in ('one', 'T|None'): print('   ', c, k, sorted(map(str, s))[:6])
SP = flow2.splits(st); bodies = collections.Counter(k[0] for k in SP)
nsplit = sum(bodies.values())
out = f'rec_{name}.txt'
if not os.path.exists(out) or '--rec' in sys.argv:
    subprocess.run([PY, os.path.join(here, 'rec.py'), d, name.lower(), name, inner, out], check=True, stdout=subprocess.DEVNULL, timeout=110)
R = eval(open(out).read())
byline = {}
for fid in st.funcs:
    m, line, n = fid.split(':', 2); byline[(m, int(line), n)] = fid
bad = []; seen = 0; RE = {f for f, _ in st.reached}
for k, types in sorted(R.items(), key=str):
    if k[0] in ('v', 'r'):
        fid = byline.get(k[1])
        if fid is None: bad.append((k, sorted(types), 'function not known')); continue
        fn = st.funcs[fid]
        if k[0] == 'v' and k[2] in ('self', 'cls', '__class__'): continue
        if k[0] == 'r' and k[1][2] == '__init__': continue
        key = ('r', fid) if k[0] == 'r' else ('v', flow2.owner_of(st, fid, k[2]), k[2]) if flow2.owner_of(st, fid, k[2]) else ('g', k[2])
        cause = '' if fid in RE else 'function not reached'
    else: key = k; cause = ''
    have = {flow2.tname(st, t) for t in NM.get(key, ())}
    seen += 1
    for t in sorted(types):
        if t not in have and not (t == 'int' and 'bool' in have and False): bad.append((k, t, cause or f'set is {sorted(have)}'))
print(f'{name}: files {len(fs)}, functions {len(st.funcs)} reached {len(RE)} (with contexts {len(st.reached)}), rounds {st.rounds}, {st.seconds*1000:.0f} ms; names {sum(cnt.values())}: '
      + ', '.join(f'{k} {cnt[k]}' for k in ('one', 'T|None', 'classes', 'functions', 'numbers', 'mixed', 'unknown'))
      + f'; splits {nsplit} in {len(bodies)} bodies; recorded names {seen}, outside a set {len(bad)}; unmodelled {dict(st.unmodelled)}')
for b in bad[:int(os.environ.get('SHOW', '12'))]: print('   OUTSIDE', b)
if '-s' in sys.argv:
    for k, (a, b) in sorted(SP.items()): print('   SPLIT', k, sorted(a), '->', sorted(b))
