# SPDX-License-Identifier: MIT
"""complex in typed code: a value of two floats."""
a = 1.5 - 2j
b: complex = complex(0.25, 3)
xs = [a, b, 1j]
print(a, b, a + b, a - b, a * b, a / b, a ** 2, a ** b, -a, abs(a), a == b, a != b, a + 1, 2 * a, 1 / a, 2.5 - a, a / 2, 3 + 4j)
print(hash(a), {a: 1}[1.5 - 2j], bool(a), a.conjugate(), a.real, xs, f"{a} {a:.2f}", str(a), repr(a), complex("1-2j"), complex(3), complex(1.5, 2.5))


def mandel(c: complex) -> int:
    z = 0j
    for i in range(200):
        if abs(z) > 2:
            return i
        z = z * z + c
    return 200


print(sum(mandel(complex(x / 40 - 2, y / 20 - 1)) for x in range(120) for y in range(40)))


def largest(zs: list[complex]) -> complex:
    best = zs[0]
    for z in zs:
        if abs(z) > abs(best):
            best = z
    return best


print(largest(xs), isinstance(a, complex))
