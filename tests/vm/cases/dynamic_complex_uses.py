# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""complex in dynamic code: powers of negative numbers, containers, patterns, defaults."""
import cmath, operator, math, json, pickle, copy
def f(x): return x
x = f(-2.0)
x **= 0.5
print(x, operator.pow(f(-2.0), 0.5), pow(-2, 0.5), math.pow(2, 0.5))
def dist(a, b):
    return (a * a + b * b) ** 0.5
print(dist(3, 4), dist(f(1), f(2.5)))
def root(v, n):
    return v ** (1 / n)
print(root(8, 3), root(-8, 3), root(-8.0, 2))
print([complex(i, j) for i in range(2) for j in range(2)], {complex(1, 1)}, complex(1, 1) in {1 + 1j: 2}, max([1j, 2j], key=abs))
print(copy.copy(1j), copy.deepcopy([1j]), complex(1, 2) == complex(1, 2.0), 1j != "a", 1j == None, 0j == 0, 0j == False)
z = 3 + 4j
match z:
    case complex():
        print("complex")
def g(z: complex = 2j, *, w=1 + 1j) -> complex:
    return z * w
print(g(), g(3j), g(w=2))
class V:
    def __init__(self, z): self.z = z
    def __repr__(self): return f"V({self.z})"
print(V(1j), [V(2 + 0j)])
print(z.real + z.imag, (2).real, (2.5).imag, (3).conjugate(), (1.5).conjugate())
print(eval_ := 1j * 1j, isinstance(z, object), type(z) is complex, type(z) == type(1j), callable(complex))
a, b = z.real, z.imag
print("{0.real} {0.imag}".format(z), str(-0j), repr(complex(-0.0, -0.0)), complex(float("inf"), float("nan")))
print(list(map(abs, [3 + 4j, -1])), sum([0.1] * 10 + [1j]), sum([1j] * 3, 2), any([0j]), all([1j]))
try:
    print(sorted([1j, 2j]))
except TypeError as e:
    print(e)
print(list(map(complex, ["1", 2])))
