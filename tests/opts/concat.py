"""concat: what it rewrites, and what it leaves."""


class Shown:
    def __str__(self) -> str:
        print("shown")
        return "s"


def noisy() -> str:
    print("noisy")
    return "n"


def rewritten(a: str, b: str, n: int, x: float) -> list[str]:
    return [
        a + b + a,
        "(" + a + ")",
        "n" + str(n),
        str(x) + noisy(),
        f"{a + b}!",
        a + f"{n}" + b,
        noisy() + str(n) + a,
        str(n) + f"{x:.2f}" + str(a),
    ]


def left(a: str, b: str, n: int, o: Shown) -> str:
    s = a
    s += a + b + a
    s = s + a + b
    out = [a + b, f"{a}{b}", str(n) + noisy(), a + str(o), f"{o}{a}", s + str(o)]
    return "".join(out)


def main() -> None:
    print(rewritten("a", "b", 1, 0.5), left("a", "b", 1, Shown()))


if __name__ == "__main__":
    main()
