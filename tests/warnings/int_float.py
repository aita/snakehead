"""An int where a float is expected: a warning at each site (cpython-diff), one silenced."""


def scale(v: float, k: float = 2) -> float:
    return v * k


def maybe(n: int) -> float | None:
    if n < 0:
        return None
    return n


def main() -> None:
    x: float = -3
    n = 4
    print(scale(n), x, maybe(n))
    y: float = 5  # snakehead: ignore[cpython-diff]
    z: float = 6  # snakehead: ignore[cpython-may-diff]
    print(y + z)


if __name__ == "__main__":
    main()
