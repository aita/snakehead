"""A union of another module's classes printed in both modules: each has its own helper for a
union's text."""

import shapes


def main() -> None:
    print(shapes.show(shapes.Dot(1)))
    v: shapes.Dot | shapes.Word = shapes.Word("q")
    print(v, repr(v), [v])


if __name__ == "__main__":
    main()
