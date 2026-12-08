"""`from typing import TYPE_CHECKING` and an `if TYPE_CHECKING:` block: a's import of shapes
and of b (which imports a) is for types only, so it does not run and is no import cycle at run
time; the names are still checked as the classes they are."""
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from tcheck_shapes import Shape
    from tcheck_b import B

print("a top", TYPE_CHECKING)


def describe(s: Shape) -> str:
    return "a " + s.label()


def named(x: B) -> str:
    return "named " + x.text()

