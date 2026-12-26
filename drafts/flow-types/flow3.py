"""Prototype 2: order-independent flow of concrete types over a hint-free program (lower bounds only).
One level of contexts: none. Fields by the object's own class; lists and tuples by the place that makes them;
functions, lambdas, bound methods and classes are values; only reached functions; a read `d.x` lets through the
classes for which a reached store or the class gives an x (until d is assigned or the branch ends).
    solve(files, entry_source) -> S (the solver's state)"""
import ast, os, collections, time
PRIM = {int: 'int', float: 'float', str: 'str', bool: 'bool', type(None): 'None', bytes: 'bytes'}
NUM = {'int', 'bool'}
class S:
    def __init__(self, narrowing=True, depth=0):
        self.depth = depth; self.ctx = None
        self.V = collections.defaultdict(set); self.changed = False
        self.classes = {}; self.funcs = {}; self.meth = {}; self.kind = {}; self.owner = {}; self.parent = {}
        self.reached = set(); self.NARROW = {}; self.SPLIT = {}; self.narrowing = narrowing; self.gfun = {}
        self.unmodelled = collections.Counter(); self.where = {}
    def add(self, k, vals):
        s = self.V[k]; n = len(s); s |= vals
        if len(s) != n: self.changed = True
    def reg(self, fn, name, mod, cls=None, par=None):
        line = min([fn.lineno] + [d.lineno for d in getattr(fn, 'decorator_list', [])])
        fid = f'{mod}:{line}:{name}'
        self.funcs[fid] = fn; self.owner[fid] = cls; self.parent[fid] = par; fn._fid = fid; fn._mod = mod
        d = [x.id for x in getattr(fn, 'decorator_list', []) if isinstance(x, ast.Name)]
        self.kind[fid] = 'static' if 'staticmethod' in d else 'class' if 'classmethod' in d else 'meth' if cls else 'fn'
        a = fn.args; loc = {x.arg for x in a.posonlyargs + a.args + a.kwonlyargs}
        if a.vararg: loc.add(a.vararg.arg)
        out = set()
        def walk(b):
            for s in b:
                if isinstance(s, (ast.Nonlocal, ast.Global)): out.update(s.names)
                if isinstance(s, ast.FunctionDef):
                    loc.add(s.name); self.reg(s, s.name, mod, None, fid); continue
                if isinstance(s, ast.ClassDef): continue
                for n in ast.walk(s):
                    if isinstance(n, ast.Name) and isinstance(n.ctx, ast.Store): loc.add(n.id)
                    if isinstance(n, (ast.FunctionDef, ast.Lambda)) and n is not s: pass
                for f in ('body', 'orelse', 'finalbody'): walk(getattr(s, f, []))
                for h in getattr(s, 'handlers', []): walk(h.body)
        if isinstance(fn, ast.FunctionDef): walk(fn.body)
        fn._loc = loc - out
        return fid
    def mro(self, c):
        out = []
        while c in self.classes:
            out.append(c); b = self.classes[c].bases; c = b[0].id if b and isinstance(b[0], ast.Name) else None
        return out
    def lookup(self, c, name, skip=0):
        for k in self.mro(c)[skip:]:
            if (k, name) in self.meth: return self.meth[(k, name)]
    def var(self, fid, name):
        f = fid
        while f is not None:
            if name in self.funcs[f]._loc: return ('v', f, self.ctx, name)
            f = self.parent.get(f)
        return ('g', name)
    def trunc(self, c, d):
        if c is None or c[0] == 'cs': return c if self.depth else None
        if not self.depth or c[1] is None or d <= 0: return (c[0], None)
        return (c[0], (c[1][0], self.trunc(c[1][1], d - 1)))
    def has(self, t, attr):
        c = t[1]
        return self.V[('f', (c, t[2]), attr)] or self.lookup(c, attr) or any(self.V[('c', k, attr)] for k in self.mro(c))
    def call(self, tok, args, kw, site=None):
        if tok[0] == 'fn':
            c = tok[2]
            if c is None and self.depth and self.parent[tok[1]] is None and self.owner[tok[1]] is None: c = ('cs', site)
            return self.callf(tok[1], c, args, kw)
        if tok[0] == 'bm': return self.callf(tok[2], self.trunc(tok[1], self.depth), [{('obj', tok[1][0], tok[1][1])}] + args, kw)
        if tok[0] == 'cm': return self.callf(tok[2], None, [{('cls', tok[1])}] + args, kw)
        if tok[0] == 'cls':
            h = (site, self.trunc(self.ctx, self.depth - 1)) if self.depth else None
            o = ('obj', tok[1], h)
            i = self.lookup(tok[1], '__init__')
            if i: self.callf(i, self.trunc((tok[1], h), self.depth), [{o}] + args, kw)
            return {o}
        return set()
    def callf(self, fid, ctx, args, kw={}):
        fn = self.funcs[fid]
        if (fid, ctx) not in self.reached: self.reached.add((fid, ctx)); self.changed = True
        ps = fn.args.posonlyargs + fn.args.args; nd = len(ps) - len(fn.args.defaults)
        for i, p in enumerate(ps):
            if i < len(args): self.add(('v', fid, ctx, p.arg), args[i])
            elif p.arg in kw: self.add(('v', fid, ctx, p.arg), kw[p.arg])
            elif i >= nd: self.add(('v', fid, ctx, p.arg), self.ev(fn.args.defaults[i - nd], None))
        return self.V[('r', fid, ctx)]
    def elems(self, t):
        if t[0] == 'list': return self.V[('e', t[1])]
        if t[0] == 'tuple': return set().union(*[self.V[('te', t[1], i)] for i in range(t[2])]) if t[2] else set()
        if t == 'str': return {'str'}
        if t == 'range': return {'int'}
        return set()
    def ev(self, e, fid):
        V = self.V
        if isinstance(e, ast.Constant): return {PRIM.get(type(e.value), 'other')}
        if isinstance(e, ast.JoinedStr): return {'str'}
        if isinstance(e, ast.Name):
            k = self.var(fid, e.id)
            if k[0] == 'g':
                if e.id in self.classes: return {('cls', e.id)}
                if e.id in self.gfun and not V[k]: return {('fn', self.gfun[e.id], None)}
            return set(self.NARROW[k]) if k in self.NARROW else set(V[k])
        if isinstance(e, ast.Lambda):
            if not hasattr(e, '_fid'):
                self.reg(e, '<lambda>', self.funcs[fid]._mod if fid else '?', None, fid)
            return {('fn', e._fid, self.ctx)}
        if isinstance(e, ast.Attribute):
            out = set(); vs = self.ev(e.value, fid)
            if isinstance(e.value, ast.Name) and self.narrowing:
                k = self.var(fid, e.value.id)
                ok = {t for t in vs if t[0] != 'obj' or t[1] not in self.classes or self.has(t, e.attr)}
                if ok != vs:
                    self.NARROW[k] = ok
                    self.SPLIT[(k, e.lineno)] = (sorted(t[1] for t in vs if t[0] == 'obj'), sorted(t[1] for t in ok if t[0] == 'obj'))
                vs = ok
            for t in vs:
                if t[0] == 'obj':
                    out |= V[('f', (t[1], t[2]), e.attr)]
                    m = self.lookup(t[1], e.attr)
                    if m: out.add(('fn', m, None) if self.kind[m] == 'static' else ('cm', t[1], m) if self.kind[m] == 'class' else ('bm', (t[1], t[2]), m))
                    for k in self.mro(t[1]): out |= V[('c', k, e.attr)]
                elif t[0] == 'cls':
                    m = self.lookup(t[1], e.attr)
                    if m: out.add(('cm', t[1], m) if self.kind[m] == 'class' else ('fn', m, None))
                    for k in self.mro(t[1]): out |= V[('c', k, e.attr)]
            return out
        if isinstance(e, ast.Call):
            args = [self.ev(a, fid) for a in e.args]; kw = {k.arg: self.ev(k.value, fid) for k in e.keywords}
            f = e.func
            if isinstance(f, ast.Name) and self.var(fid, f.id)[0] == 'g' and f.id not in self.classes and f.id not in self.gfun and not V[('g', f.id)]:
                u = set().union(*args) if args else set()
                B = {'range': {'range'}, 'len': {'int'}, 'print': {'None'}, 'isinstance': {'bool'}, 'str': {'str'}, 'int': {'int'}, 'float': {'float'},
                     'round': {'int'}, 'abs': u, 'max': u, 'min': u, 'sqrt': {'float'}, 'sin': {'float'}, 'cos': {'float'}, 'bool': {'bool'},
                     'perf_counter_ns': {'int'}, 'ord': {'int'}, 'chr': {'str'}}
                if f.id in B: return B[f.id]
                if f.id[:1].isupper(): return {('obj', f.id, None)}
                self.unmodelled['call ' + f.id] += 1; return set()
            if isinstance(f, ast.Attribute) and isinstance(f.value, ast.Call) and isinstance(f.value.func, ast.Name) and f.value.func.id == 'super':
                out = set(); cls = self.owner[fid]; m = self.lookup(cls, f.attr, 1)
                if m:
                    for t in set(V[('v', fid, self.ctx, self.funcs[fid].args.args[0].arg)]): out |= self.callf(m, self.ctx, [{t}] + args, kw)
                return out
            out = set()
            if isinstance(f, ast.Attribute):
                for t in self.ev(f.value, fid):
                    if t[0] == 'list':
                        if f.attr in ('append', 'add', 'insert', 'extend'):
                            self.add(('e', t[1]), args[-1] if f.attr != 'extend' else set().union(*[self.elems(x) for x in args[-1]])); out.add('None')
                        elif f.attr == 'pop': out |= V[('e', t[1])]
                        elif f.attr == 'sort':
                            for k in kw.get('key', ()): self.call(k, [V[('e', t[1])]], {}, (e.lineno, e.col_offset))
                            out.add('None')
                        elif f.attr in ('remove', 'clear', 'reverse'): out.add('None')
                        elif f.attr in ('index', 'count'): out.add('int')
                        elif f.attr == 'copy': out.add(t)
                        else: self.unmodelled['list.' + f.attr] += 1
                    elif t == 'str':
                        out |= {'startswith': {'bool'}, 'endswith': {'bool'}, 'find': {'int'}, 'isdigit': {'bool'}}.get(f.attr, {'str'})
                    elif isinstance(t, str) and t not in ('None',): self.unmodelled[t + '.' + f.attr] += 1
            for t in self.ev(f, fid): out |= self.call(t, args, kw, (e.lineno, e.col_offset, self.funcs[fid]._mod if fid else ''))
            return out
        if isinstance(e, ast.BinOp):
            l, r = self.ev(e.left, fid), self.ev(e.right, fid); out = {t for t in l | r if t[0] in ('list', 'tuple')}
            if isinstance(e.op, ast.Div):
                if (l | r) & (NUM | {'float'}): out.add('float')
            else:
                if 'float' in l and r & (NUM | {'float'}) or 'float' in r and l & (NUM | {'float'}): out.add('float')
                if l & NUM and r & NUM: out.add('int')
                if 'str' in l and ('str' in r or r & NUM) or 'str' in r and l & NUM: out.add('str')
                if isinstance(e.op, ast.Mod) and 'str' in l: out.add('str')
            return out
        if isinstance(e, ast.BoolOp): return set().union(*[self.ev(v, fid) for v in e.values])
        if isinstance(e, ast.Compare):
            self.ev(e.left, fid); [self.ev(c, fid) for c in e.comparators]; return {'bool'}
        if isinstance(e, ast.UnaryOp):
            o = self.ev(e.operand, fid); return {'bool'} if isinstance(e.op, ast.Not) else {'int' if t == 'bool' else t for t in o}
        if isinstance(e, ast.IfExp): self.ev(e.test, fid); return self.ev(e.body, fid) | self.ev(e.orelse, fid)
        if isinstance(e, ast.List):
            site = (e.lineno, e.col_offset, fid, self.ctx)
            for x in e.elts: self.add(('e', site), self.ev(x, fid))
            return {('list', site)}
        if isinstance(e, ast.Tuple):
            site = (e.lineno, e.col_offset, fid, self.ctx)
            for i, x in enumerate(e.elts): self.add(('te', site, i), self.ev(x, fid))
            return {('tuple', site, len(e.elts))}
        if isinstance(e, ast.Subscript):
            out = set()
            if isinstance(e.slice, ast.Slice):
                for p in (e.slice.lower, e.slice.upper, e.slice.step):
                    if p: self.ev(p, fid)
                return {t for t in self.ev(e.value, fid) if t[0] in ('list',) or t == 'str'}
            self.ev(e.slice, fid)
            for t in self.ev(e.value, fid):
                if t[0] == 'tuple' and isinstance(e.slice, ast.Constant) and isinstance(e.slice.value, int) and 0 <= e.slice.value < t[2]:
                    out |= V[('te', t[1], e.slice.value)]
                else: out |= self.elems(t)
            return out
        self.unmodelled[type(e).__name__] += 1
        return set()
    def assign(self, t, vals, fid):
        if isinstance(t, ast.Name):
            k = self.var(fid, t.id); self.add(k, vals); self.NARROW.pop(k, None)
        elif isinstance(t, ast.Attribute):
            for o in self.ev(t.value, fid):
                if o[0] == 'obj': self.add(('f', (o[1], o[2]), t.attr), vals)
                elif o[0] == 'cls': self.add(('c', o[1], t.attr), vals)
        elif isinstance(t, ast.Subscript):
            self.ev(t.slice, fid) if not isinstance(t.slice, ast.Slice) else None
            for o in self.ev(t.value, fid):
                if o[0] == 'list': self.add(('e', o[1]), vals if not isinstance(t.slice, ast.Slice) else set().union(*[self.elems(x) for x in vals]))
        elif isinstance(t, (ast.Tuple, ast.List)):
            for i, x in enumerate(t.elts):
                self.assign(x, set().union(*[self.V[('te', v[1], i)] if v[0] == 'tuple' and i < v[2] else self.elems(v) for v in vals]) if vals else set(), fid)
    def branch(self, body, fid):
        keep = dict(self.NARROW); self.run(body, fid); self.NARROW.clear(); self.NARROW.update(keep)
    def run(self, body, fid, cls=None):
        for s in body:
            if isinstance(s, ast.Assign):
                v = self.ev(s.value, fid)
                for t in s.targets:
                    if cls and isinstance(t, ast.Name):
                        self.add(('c', cls, t.id), {('obj', cls, None)} if 'Enum' in [b.id for b in self.classes[cls].bases if isinstance(b, ast.Name)] else v)
                    else: self.assign(t, v, fid)
            elif isinstance(s, ast.AugAssign): self.assign(s.target, self.ev(ast.BinOp(s.target, s.op, s.value), fid), fid)
            elif isinstance(s, ast.Return): self.add(('r', fid, self.ctx), self.ev(s.value, fid) if s.value else {'None'})
            elif isinstance(s, ast.Expr): self.ev(s.value, fid)
            elif isinstance(s, (ast.If, ast.While)):
                self.ev(s.test, fid); self.branch(s.body, fid); self.branch(s.orelse, fid)
            elif isinstance(s, ast.For):
                it = self.ev(s.iter, fid); self.assign(s.target, set().union(*[self.elems(t) for t in it]) if it else set(), fid)
                self.branch(s.body, fid); self.branch(s.orelse, fid)
            elif isinstance(s, ast.FunctionDef):
                if fid is not None: self.add(self.var(fid, s.name), {('fn', s._fid, self.ctx)})
            elif isinstance(s, (ast.Raise, ast.Assert)):
                for n in ast.iter_child_nodes(s):
                    if isinstance(n, ast.expr): self.ev(n, fid)
            elif isinstance(s, (ast.Pass, ast.Break, ast.Continue, ast.Nonlocal, ast.Global, ast.Import, ast.ImportFrom, ast.ClassDef)): pass
            else: self.unmodelled[type(s).__name__] += 1
def falls(body):
    s = body[-1] if body else None
    if isinstance(s, (ast.Return, ast.Raise)): return False
    if isinstance(s, ast.If): return falls(s.body) or falls(s.orelse)
    if isinstance(s, ast.While) and isinstance(s.test, ast.Constant) and s.test.value is True: return False
    return True
def solve(files, entry, narrowing=True, depth=0):
    st = S(narrowing, depth); tops = []; t0 = time.perf_counter()
    for a in files:
        mod = os.path.basename(a); m = ast.parse(open(a).read()); tops.append((mod, m.body))
        for s in m.body:
            if isinstance(s, ast.FunctionDef): st.gfun[s.name] = st.reg(s, s.name, mod)
            elif isinstance(s, ast.ClassDef):
                assert s.name not in st.classes, s.name
                st.classes[s.name] = s; s._mod = mod
                for f in s.body:
                    if isinstance(f, ast.FunctionDef): st.meth[(s.name, f.name)] = st.reg(f, f.name, mod, s.name)
    tops.append(('<entry>', ast.parse(entry).body))
    st.rounds = 0
    while True:
        st.changed = False; st.rounds += 1; st.SPLIT.clear()
        for mod, b in tops:
            st.ctx = None; st.NARROW.clear(); st.run([s for s in b if not isinstance(s, (ast.FunctionDef, ast.ClassDef))], None)
            for s in b:
                if isinstance(s, ast.ClassDef): st.run([x for x in s.body if isinstance(x, ast.Assign)], None, s.name)
        for fid, ctx in list(st.reached):
            fn = st.funcs[fid]; st.NARROW.clear(); st.ctx = ctx
            if isinstance(fn, ast.Lambda): st.add(('r', fid, ctx), st.ev(fn.body, fid))
            else:
                st.run(fn.body, fid)
                if falls(fn.body): st.add(('r', fid, ctx), {'None'})
        if not st.changed: break
    st.NARROW.clear(); st.seconds = time.perf_counter() - t0
    return st
def flat(t):
    """A value without its contexts."""
    if isinstance(t, str): return t
    return {'obj': lambda: ('obj', t[1]), 'cls': lambda: t, 'fn': lambda: ('fn', t[1]), 'bm': lambda: ('bm', t[1][0], t[2]), 'cm': lambda: t,
            'list': lambda: ('list',), 'tuple': lambda: ('tuple',)}[t[0]]()
def tname(st, t):
    """The name CPython's type() has for a value of the set."""
    if isinstance(t, str): return {'None': 'NoneType'}.get(t, t)
    return t[1] if t[0] == 'obj' else {'cls': 'type', 'fn': 'function', 'bm': 'method', 'cm': 'method', 'list': 'list', 'tuple': 'tuple'}[t[0]]
def base(st, cs):
    ms = [st.mro(c) for c in cs]
    for k in ms[0] if ms else []:
        if all(k in m for m in ms): return k
def classify(st, s):
    t = s - {'None'}; objs = {x[1] for x in t if x[0] == 'obj'}; fns = {x for x in t if x[0] in ('fn', 'bm', 'cm')}
    if not s: return 'unknown'
    if len(t) <= 1: return 'one' if len(s) == len(t) or not t else 'T|None'
    if fns == t: return 'functions'
    if len(objs) == len(t): return 'classes'
    if t <= {'int', 'float', 'bool'}: return 'numbers'
    return 'mixed'
def owner_of(st, fid, name):
    f = fid
    while f is not None:
        if name in st.funcs[f]._loc: return f
        f = st.parent.get(f)
def names(st):
    """key -> set, without contexts: parameters but self/cls, results, locals of reached functions; fields by class; module variables."""
    out = collections.defaultdict(set); reached = {f for f, c in st.reached}
    for k, s in st.V.items():
        if k[0] in ('e', 'te'): continue
        if k[0] == 'v':
            fn = st.funcs[k[1]]
            if k[1] not in reached or st.kind[k[1]] in ('meth', 'class') and fn.args.args and k[3] == fn.args.args[0].arg: continue
            key = ('v', k[1], k[3])
        elif k[0] == 'r':
            fn = st.funcs[k[1]]
            if k[1] not in reached or isinstance(fn, ast.FunctionDef) and fn.name == '__init__': continue
            key = ('r', k[1])
        elif k[0] == 'f': key = ('f', k[1][0], k[2])
        else: key = k
        if k[0] in ('f', 'c', 'g') and not s: continue
        out[key] |= {flat(t) for t in s}
    return out
def splits(st):
    """the narrowings a body needs: (function, name, line) -> classes before, after, over all contexts"""
    out = {}
    for (k, line), (was, now) in st.SPLIT.items():
        if now and was != now:
            a, b = out.setdefault((k[1], k[3], line), (set(), set())); a.update(was); b.update(now)
    return out
