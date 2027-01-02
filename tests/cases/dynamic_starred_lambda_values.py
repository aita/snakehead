# snakehead: mode=python
# A lambda with *args held in a local, called at once, and at the top.
def f(o):
    g = lambda *a, k=o + 1: (a, k)
    return g(1), (lambda *a, k=3, **z: (a, k, z))(2, y=1)
print(f(4))
h = lambda *a, k=[1]: k
print(h())
