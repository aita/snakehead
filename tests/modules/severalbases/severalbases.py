# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""isinstance() and issubclass() of another module's classes with several bases."""
import shapes
from shapes import B, D, Sub as S
from shapes import A as AA
class E(D):
    pass
for x in [B(), D(), E(), S(), AA()]:
    print(type(x).__name__, isinstance(x, B), isinstance(x, shapes.B), isinstance(x, AA), issubclass(type(x), D))
print(E().b(), E().a())
