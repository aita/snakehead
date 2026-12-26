# SPDX-License-Identifier: MIT
"""A function whose first parameter has no hint and whose *args has one."""
def f(n, *xs: int) -> int:
    return n + sum(xs)
def main() -> None:
    print(f(1, 2, 3))
main()
