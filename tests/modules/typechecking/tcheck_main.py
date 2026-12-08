"""A program with an `if TYPE_CHECKING:` block: the type-only import of b in a.py does
not run, so a then b initialise as CPython initialises them."""
import tcheck_a
import tcheck_b
from tcheck_shapes import Shape

print("main top")


def main() -> None:
    print(tcheck_a.describe(Shape(3)))
    print(tcheck_b.B(7).text())
    print(tcheck_a.named(tcheck_b.B(5)))


if __name__ == "__main__":
    main()
