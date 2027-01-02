# snakehead: mode=python
# sys.stdout and sys.stderr assigned: an io.StringIO, one another, and back.
import sys, io
old = sys.stdout
sys.stdout = io.StringIO()
print("captured")
s = sys.stdout.getvalue()
sys.stdout = old
print("got", repr(s))


import sys, io
def capture(f, *a):
    saved = sys.stdout
    buf = sys.stdout = io.StringIO()
    try: f(*a)
    finally: sys.stdout = saved
    return buf.getvalue()
print([capture(print, 1, 2), capture(lambda: sys.stdout.write("w"))])


import sys, io
sys.stderr = io.StringIO()
print("e", file=sys.stderr); sys.stderr.write("f")
t = sys.stderr.getvalue(); sys.stderr = sys.__stderr__
print(repr(t)); print("back", file=sys.stderr)
sys.stdout = sys.stderr; print("to err"); sys.stdout = sys.__stdout__; print("out")


import io
from contextlib import redirect_stdout
import sys
class Tee:
    def __init__(self): self.n = 0
    def __enter__(self): self.old = sys.stdout; self.buf = io.StringIO(); sys.stdout = self.buf; return self
    def __exit__(self, *a): sys.stdout = self.old
with Tee() as t: print("in")
print(t.buf.getvalue(), end="")
