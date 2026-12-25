"""math.gamma() and math.lgamma() give CPython's own values, to the last bit."""

import math


def main() -> None:
    xs = [0.5, 1.5, 2.5, 5.0, 10.1, 23.0, 24.0, 50.3, 100.7, 143.7, 170.2, 171.5, -0.5, -1.5, -20.3, -100.1, -150.5, -190.25, -300.5]
    xs += [1e-10, 1e-21, -1e-21, 1e-308, 0.1, 2.0000001, 3.7e5, 1e15, 1e300, 1.0, 2.0]
    for x in xs:
        try:
            print(x, math.gamma(x), end=" ")
        except OverflowError as e:
            print(x, e, end=" ")
        print(math.lgamma(x))


main()
