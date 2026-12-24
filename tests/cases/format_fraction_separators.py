# SPDX-License-Identifier: MIT
# CPython 3.14's separators in the digits after the point, and a fill of "." before an alignment.
def show(x: float, spec: str) -> str:
    return f"{x:{spec}}"


def main() -> None:
    x = 1234567.891234567
    print(f"{x:,.6_f} {x:.4,e} {x:._f} {x:.9_g} {x:030_.7,f} {x:.3_%} {x:._} {x:.12,}")
    print(f"{x:.>20.1f} {5:.>6} {'ab':.<5}")
    for spec in [",.6_f", ".4,e", "._f", "030_.7,f", ".1_f", ".0,f", "#.0_f", "+.,"]:
        print(spec, show(x, spec), show(-0.000123456789, spec), show(float("inf"), spec))


main()
