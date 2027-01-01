# SPDX-License-Identifier: MIT
"""An int, a float or a bool where a complex is expected: converted, as mypy takes it (the texts of the values would differ)."""


def turned(z: complex) -> complex:
    return z * 1j


def size(z: complex = 0) -> float:
    return abs(z)


def half() -> complex:
    return 0.5


def maybe(z: complex | None) -> float:
    return -1.0 if z is None else z.real + 0.25


print(turned(1.5), turned(2), turned(True), turned(1 + 2j))
print(size(1j), size(-3.0), size(3 + 4j))
x: complex = 3
x += 1j
print(x, half() + 1j, half() == 0.5)
zs: list[complex] = [1, 2.0, 1j]
print(sum([z.real for z in zs], 0.0), zs[0] == 1, zs[2])
print(maybe(2), maybe(1.5), maybe(None), maybe(4j))
