"""fuse: what it rewrites, and each precondition that fails."""

from collections.abc import Callable


def later(x: int) -> int:
    print(x)
    return x


def rewritten(xs: list[int], fs: list[float], start: int) -> None:
    print(sum(x for x in xs), sum([x for x in xs], start), sum([x for x in xs], later(1)), sum([f for f in fs], 0.5))
    print(min(x for x in xs), max([(x, "a") for x in xs]), min([x for x in xs], default=start))
    print(len([x for x in xs if x > 1]), sorted(x for x in xs), sorted([x for x in xs], key=later, reverse=True))


def left(xs: list[int], fs: list[float]) -> None:
    print(sum([f for f in fs], float(later(1))))
    print(min([x for x in xs], default=later(1)), max((str(x) for x in xs if x > 9), default=str(later(2))))
    print(max([x for x in xs], key=later), min([x > 1 for x in xs]))


def no_candidate(xs: list[int], ds: dict[int, int]) -> None:
    ys = [x for x in xs]
    print(sum(ys), len({x for x in xs}), any(x > 1 for x in xs), sorted(ds), min(1, 2))


def shared(xs: list[int]) -> Callable[[], int]:
    total = 0

    def add() -> int:
        nonlocal total
        total += 1
        return total

    print(sum([add() for x in xs], total))
    return add


def main() -> None:
    rewritten([3, 1, 2], [0.5], 4)
    left([3, 1, 2], [0.5])
    no_candidate([1], {1: 2})
    print(shared([1])())


if __name__ == "__main__":
    main()
