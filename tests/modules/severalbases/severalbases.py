# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""isinstance() and issubclass() of another module's classes with several bases."""
import shapes
from asks import by_module, in_function
from shapes import B, D, Sub as S
from shapes import A as AA
class E(D):
    pass
for x in [B(), D(), E(), S(), AA()]:
    print(type(x).__name__, isinstance(x, B), isinstance(x, shapes.B), isinstance(x, AA), issubclass(type(x), D))
print(E().b(), E().a())
def ask(x, kinds):
    return [isinstance(x, k) for k in kinds]
def imported_here(x):
    from shapes import B as Z
    return isinstance(x, Z)
for x in [B(), D(), E(), AA()]:
    print(ask(x, [B, shapes.A, D]), imported_here(x), by_module(x), in_function(x))
shapes.B.n = 4
print(D.n, E().n)
setattr(B, "n", 5)
print(D.n, shapes.B.n)
