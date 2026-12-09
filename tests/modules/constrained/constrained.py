"""A constrained generic class's combinations used from another module: MSVC's module
form linked none of the explicit specialisations of their member functions, nor the generic
method's member templates, while clang's and the header form did. Each is used both here and
in the defining module."""
from boxes import Box, Grid, local_use


def main() -> None:
    local_use()
    b = Box(3)
    print(b.x, b.twice(), b.bump([1, 2]), b.label())
    f: Box[float] = Box(1.5)
    print(f.x, f.twice(), f.bump(7), f.bump("t"))
    g = Grid(2, 3)
    h: Grid[float, int] = Grid(0.5, 4)
    print(g.total(), h.total())


if __name__ == "__main__":
    main()
