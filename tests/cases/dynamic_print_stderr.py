# snakehead: mode=python
# print(*xs, file=sys.stderr) and file=sys.stdout.
import sys
def f(*a, **k): print(*a, file=sys.stderr, **k)
print(*[1, 2], file=sys.stderr, sep="-")
print(*[1, 2], file=sys.stdout, flush=True)
f(1, "x", end="!\n")
g = lambda *a: print("log", *a, file=sys.stderr)
g(3)
try: print(*[1], "a", sep=b"")
except TypeError as e: print(e)
