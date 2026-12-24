"""@noalloc on generic functions that allocate for none of the types: comparisons, a float bound's
arithmetic, a true division."""
from snakehead.pragma import noalloc


@noalloc
def smaller[T: (int, str)](a: T, b: T) -> bool:
    return a < b or a == b


@noalloc
def squared[T: float](a: T) -> float:
    return a * a


@noalloc
def halved[T: (int, float)](a: T) -> float:
    return a / 2


@noalloc
def largest[T: (int, float, str)](xs: list[T]) -> T:
    best = xs[0]
    for x in xs:
        if best < x:
            best = x
    return best


def main() -> None:
    print(smaller("a", "b"), smaller(2, 1), squared(1.5), halved(3), halved(2.5))
    print(largest([1, 3, 2]), largest(["b", "a"]), largest([0.5, 0.25]))


if __name__ == "__main__":
    main()
