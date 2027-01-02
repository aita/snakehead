# snakehead: mode=python
# contextlib.redirect_stdout and redirect_stderr: to a StringIO, to a file, to the other output, one in another.
import io, contextlib, sys
buf = io.StringIO()
with contextlib.redirect_stdout(buf):
    print("hidden"); print(1, 2, sep="-", end="!\n")
print("shown", repr(buf.getvalue()))

from contextlib import redirect_stdout, redirect_stderr
from io import StringIO
import sys
def say(): print("in say")
f = StringIO()
with redirect_stdout(f) as g:
    say(); sys.stdout.write("w\n")
    print("now", len(f.getvalue()), file=sys.stderr)
    f.write("own\n"); print("after")
print(f.getvalue().split(), g is f)
e = StringIO()
with redirect_stderr(e): print("err", file=sys.stderr); sys.stderr.write("x")
print(repr(e.getvalue()))
b = StringIO()
with redirect_stdout(b), redirect_stderr(b):
    print("1"); print("2", file=sys.stderr); print("3")
print(repr(b.getvalue()))
a1, a2 = StringIO(), StringIO()
with redirect_stdout(a1):
    print("a")
    with redirect_stdout(a2): print("b")
    print("c")
print(repr(a1.getvalue()), repr(a2.getvalue()))
try:
    with redirect_stdout(a1): print("d"); raise ValueError("v")
except ValueError as x: print("caught", x, repr(a1.getvalue()))
def capture(fn, *a):
    out = StringIO()
    with redirect_stdout(out): r = fn(*a)
    return r, out.getvalue()
def add(x, y): print("adding", x, y); return x + y
print(capture(add, 1, 2))

import contextlib, io, os, sys, tempfile
p = os.path.join(tempfile.gettempdir(), "snk_redirect.txt")
with open(p, "w") as f, contextlib.redirect_stdout(f):
    print("to file"); f.write("own\n"); print("end")
with open(p) as f: print(f.read().split("\n"))
os.remove(p)
with open(os.devnull, "w") as n:
    with contextlib.redirect_stdout(n): print("gone")
with contextlib.redirect_stdout(sys.stderr): print("to stderr"); print("and", file=sys.stderr)
r = contextlib.redirect_stdout(io.StringIO())
with r as s: print("x"); print("y")
print(repr(s.getvalue()))
s.seek(0); print(s.readline(), end=""); print(s.read(), end="")

