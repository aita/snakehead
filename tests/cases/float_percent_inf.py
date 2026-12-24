# SPDX-License-Identifier: MIT
# "#" and "%" of an infinity or a nan: no point is added; a finite value whose hundredfold is
# past a float's range prints as an infinity.
def main() -> None:
    for x in [float("inf"), float("-inf"), float("nan"), 1e307, -1e307, 0.5]:
        print(f"{x:#%} {x:%} {x:#.0%} {x:#012%} {x:#f} {x:#g} {x:#e}")


main()
