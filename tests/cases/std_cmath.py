# SPDX-License-Identifier: MIT
"""cmath in typed code, against CPython at the special values of each function."""
import cmath
from collections.abc import Callable

VALUES = [0.0, -0.0, 1.0, -1.0, 0.5, -3.5, 100.0, 1e308, -1e308, 5e-324, 1e-310, 710.0, -710.5, float("inf"), float("-inf"), float("nan")]


def show(name: str, f: Callable[[complex], complex]) -> None:
    for x in VALUES:
        row: list[str] = []
        for y in VALUES:
            try:
                row.append(repr(f(complex(x, y))))
            except (ValueError, OverflowError) as e:
                row.append(str(e))
        print(name, x, "; ".join(row))


show("acos", lambda z: cmath.acos(z))
show("acosh", lambda z: cmath.acosh(z))
show("asin", lambda z: cmath.asin(z))
show("asinh", lambda z: cmath.asinh(z))
show("atan", lambda z: cmath.atan(z))
show("atanh", lambda z: cmath.atanh(z))
show("cos", lambda z: cmath.cos(z))
show("cosh", lambda z: cmath.cosh(z))
show("exp", lambda z: cmath.exp(z))
show("log", lambda z: cmath.log(z))
show("log10", lambda z: cmath.log10(z))
show("sin", lambda z: cmath.sin(z))
show("sinh", lambda z: cmath.sinh(z))
show("sqrt", lambda z: cmath.sqrt(z))
show("tan", lambda z: cmath.tan(z))
show("tanh", lambda z: cmath.tanh(z))
show("square", lambda z: z * z)
show("inverse", lambda z: 1 / z if z else z)
show("power", lambda z: z ** (0.5 + 1j) if z else z)
from cmath import phase, polar, rect
z = 1 + 1j
print(cmath.sqrt(-1 + 0j), cmath.exp(1j * cmath.pi), phase(z), polar(z), rect(1.0, 2.0), cmath.log(z), cmath.log(z, 2 + 0j), cmath.sin(z), cmath.isclose(z, z), cmath.isnan(z), cmath.sqrt(4), cmath.exp(0.5), cmath.inf, cmath.infj, cmath.nanj)
