"""Recorder under CPython: the types of parameters, results and locals of every function of the program's files, and of
the fields of every object seen as a self.  usage: python rec.py DIR MODULE CLASS INNER OUT"""
import sys, os
d, mod, cls, inner, out = sys.argv[1:6]
d = os.path.realpath(d); sys.path.insert(0, d)
R = {}; N = {}
def note(k, v):
    R.setdefault(k, set()).add(type(v).__name__)
def prof(frame, event, arg):
    co = frame.f_code
    if event not in ('call', 'return') or not co.co_filename.startswith(d): return
    n = N.get(co, 0) + 1; N[co] = n
    if n > 400 and n % 97: return      # every call and return of the first 200, then one in 97
    f = (os.path.basename(co.co_filename), co.co_firstlineno, co.co_name)
    loc = frame.f_locals
    if event == 'call':
        for n in co.co_varnames[:co.co_argcount]:
            if n in loc: note(('v', f, n), loc[n])
    else:
        note(('r', f), arg)
        for n, v in loc.items():
            note(('v', f, n), v)
        s = loc.get('self')
        if s is not None and hasattr(s, '__dict__'):
            for n, v in vars(s).items(): note(('f', type(s).__name__, n), v)
m = __import__(mod); b = getattr(m, cls)()
sys.setprofile(prof)
b.inner_benchmark_loop(int(inner))
sys.setprofile(None)
open(out, 'w').write(repr(R))
