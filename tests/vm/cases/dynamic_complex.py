# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""complex in dynamic code: its operators with every kind of number, its text, its errors."""
def f(x): return x
xs = [1.5 - 2j, 2, 3.5, 1j, True, -0.5]
for x in xs:
    for y in xs:
        print(x + y, x - y, x * y, x / y, x == y, x != y, end=" ")
        print(x ** y)
print(f(-8.0) ** (1 / 3), (-8) ** 0.5, pow(f(-2), 0.5), f(-1.5) ** 2, f(-2.0) ** -1)
z = complex(1, 2)
z += 1
z **= 2
print(z, complex("1+2j"), complex(" ( 3 ) "), complex(), complex(2.5), complex(1j, 2j), complex(imag=2), type(z), type(z).__name__, isinstance(z, complex), isinstance(1, complex), isinstance(z, (int, complex)))
print({1: "a"}.get(1 + 0j), {2 + 0j: "b"}.get(2), len({1, 1 + 0j, 1.0}), hash(1 + 0j), hash(2.5 + 1j) == hash(2.5 + 1j))
print(z.real, z.imag, z.conjugate(), abs(3 + 4j), bool(0j), -z, +z, f"{z:.2f}|{z:>20}|{z!r}|{z!s}", "%s %r" % (z, z), "{:.1f}".format(z), format(z, "+.3e"), str(z))
print(sum([1j, 2, 3.5]), sum([1 + 1j, 2j]), sorted([abs(q) for q in [3 + 4j, 1j]]))
for g in [lambda: 1j < 2, lambda: 1j < 1j, lambda: int(1j), lambda: float(1j), lambda: 1j // 1, lambda: 1j % 2, lambda: 1j / 0, lambda: 0j ** -1, lambda: complex("x"), lambda: complex([]), lambda: complex("1", 2), lambda: complex(1, "a"), lambda: 1j + "a", lambda: "a" * 1j, lambda: divmod(1j, 2), lambda: round(1j), lambda: [1][z], lambda: 1e200 * (1e200 + 1j) ** 3, lambda: abs(1.7e308 + 1.7e308j), lambda: complex(1, 2, 3), lambda: complex(a=1), lambda: z.real.foo]:
    try:
        print("ok", g())
    except Exception as e:
        print(type(e).__name__, e)


class C:
    def __complex__(self):
        return 2 + 3j


class F:
    def __float__(self):
        return 2.5


print(complex(C()), complex(F()), complex(F(), 1))
print([1j, 2.0], (1j,), {1j: 1}, 1j in [1, 1j], [1j].index(1j), z is not None)
