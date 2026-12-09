# error: 6:1: more than the 64 compiled per function
"""Each combination of constrained type parameters is a specialisation of its own: seven
parameters of two types each would be 128, more than the 64 one function is compiled for."""


def total[A: (int, float), B: (int, float), C: (int, float), D: (int, float), E: (int, float), F: (int, float), G: (int, float)](
        a: A, b: B, c: C, d: D, e: E, f: F, g: G) -> float:
    return a * 1 + b * 1 + c * 1 + d * 1 + e * 1 + f * 1 + g * 1.0


def main() -> None:
    print(total(1, 2, 3, 4, 5, 6, 7))


if __name__ == "__main__":
    main()
