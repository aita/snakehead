# python: >= 3.13
"""math.fma (new in CPython 3.13) from snakehead's standard modules, against CPython's:
corpus_test skips it under an older CPython (the oracle's 3.12)."""

import math


def main() -> None:
    print(math.fma(2.0, 3.0, 4.0), math.fma(0.1, 10.0, -1.0), math.fma(-0.0, 1.0, 0.0), math.fma(1.0, 1.0, -1.0))
    print(math.fma(1e308, 10.0, -math.inf), math.fma(math.inf, 2.0, 1.0), math.isnan(math.fma(math.nan, 0.0, 1.0)))
    print(math.fma(2, 3, 4), math.fma(1.0 + 2.0**-52, 1.0 - 2.0**-52, -1.0))


if __name__ == "__main__":
    main()
