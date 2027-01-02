# snakehead: mode=python
# print(*a, **k).
import sys, io
def log(*a, **k): print("LOG", *a, **k)
log(1, 2); log("a", "b", sep="-"); log("x", end="|\n"); log()
b = io.StringIO(); log("f", file=b); log("g", file=b, sep="+", flush=True); print(repr(b.getvalue()))
opts = {"sep": ","}; print(1, 2, **opts); print(*[3, 4], **opts, end=".\n")
log("err", file=sys.stderr); log("fl", flush=True)
try: log(1, nope=2)
except TypeError as e: print("TypeError")
p = print; p("as value", 1, sep=":")
