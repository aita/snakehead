"""A KeyError 450 levels down a recursion through a Callable: every frame, the outermost too (one
jump leaves them all)."""
from collections.abc import Callable


def again(n: int, k: Callable[[int, int], int]) -> int:
    if n == 0:
        d: dict[int, int] = {}
        return d[n]
    return k(n - 1, 0)


def go(n: int, z: int) -> int:
    return again(n, go)


def main() -> None:
    print(go(450, 0))


if __name__ == "__main__":
    main()
