# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""cmath in dynamic code, whose functions take any number."""
import cmath
from cmath import phase, polar, rect
z = 1 + 1j
print(cmath.sqrt(-1 + 0j), cmath.exp(1j * cmath.pi), phase(z), polar(z), rect(1.0, 2.0), cmath.log(z), cmath.log(z, 2 + 0j), cmath.sin(z), cmath.isclose(z, z), cmath.isnan(z), cmath.inf, cmath.infj, cmath.nanj)
print(cmath.sqrt(-1), cmath.exp(2), polar(-3), cmath.log(5, 2), rect(1, 2))
