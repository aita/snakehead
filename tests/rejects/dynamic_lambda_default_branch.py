# error: 3:42: a lambda with only plain parameters is supported
# snakehead: mode=python
def f(o): return None if o is None else (lambda *a, k=o.x: k)
def g(o): return o and (lambda *a, k=o.x: k)
print(f(None), g(None))
