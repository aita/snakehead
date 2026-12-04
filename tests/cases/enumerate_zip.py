"""enumerate() and zip(): in for loops (a loop over enumerate's source itself, with a
count), in comprehensions, nested in each other, as values (iterators) taken by list(),
dict(), set(), sorted() and next(), over lists, strs, dict views, generators and other
iterators; zip() stops at its shortest source, taking the sources in order."""
from collections.abc import Iterator


def countdown(n: int) -> Iterator[int]:
    while n > 0:
        print("yield", n)
        yield n
        n -= 1


class Grid:
    def __init__(self) -> None:
        self.rows = [[1, 2], [3, 4], [5, 6]]

    def total(self) -> int:
        t = 0
        for y, row in enumerate(self.rows):
            for x, v in enumerate(row, 1):
                t += x * y * v
        return t


def guarded() -> Iterator[int]:
    try:
        for v in [1, 2, 3]:
            yield v
    finally:
        print("gen closed")


def plus(a: int, b: int) -> int:
    return a + b


def closing() -> None:
    # a source left when another ends is closed then, as CPython drops it
    for p in zip(guarded(), [10, 20]):
        print(p)
    print("after zip")
    for q in zip([10, 20], guarded()):
        print(q)
    print("after zip, reversed")
    print(list(map(plus, guarded(), [10])))
    print("after map")


def start_cell() -> None:
    n = 10

    def bump() -> list[int]:
        nonlocal n
        n = 100
        return [7, 8]

    # CPython reads start after the source: 100
    for i, v in enumerate(bump(), n):
        print(i, v)


def main() -> None:
    names = ["ann", "bob", "cy"]
    scores = [3.5, 1.0, 2.25, 9.0]
    for i, name in enumerate(names):
        print(i, name)
    for i, name in enumerate(names, start=10):
        if i == 11:
            continue
        print(i, name)
    for pair in enumerate("ab"):
        print(pair)
    for name, score in zip(names, scores):
        print(name, score)
    for a, b, c in zip(names, scores, "xyzw"):
        print(a, b, c)
    for k, ns in enumerate(zip(names, scores)):
        print(k, ns[0], ns[1])
    d = {"x": 1, "y": 2}
    for i, key in enumerate(d):
        print(i, key)
    for i, kv in enumerate(d.items()):
        print(i, kv)
    for i, n in enumerate(countdown(3)):
        print("got", i, n)
    # zip takes from its sources in order and stops at the first that ends: the generator's
    # element taken before the list ended is dropped
    for n, name in zip(countdown(5), names):
        print(n, name)
    print([i * s for i, s in enumerate(scores)])
    print({name: i for i, name in enumerate(names)})
    print(list(zip(names, scores)))
    print(list(enumerate(names, 1)))
    print(dict(zip(names, scores)))
    print(dict(enumerate(names)))
    print(sorted(set(zip([2, 1, 2], [0, 0, 0]))))
    print(sum(a * b for a, b in zip([1, 2, 3], [4, 5, 6])))
    it = zip(names, scores)
    print(next(it), next(it))
    for rest in it:
        print("rest", rest)
    e = enumerate(names)
    print(next(e))
    print(list(e))
    print(list(zip(names)))
    print(Grid().total())
    pairs = [(1, "a"), (2, "b")]
    nums, letters = [n for n, _ in pairs], [s for _, s in pairs]
    print(list(zip(nums, letters, nums)))
    closing()
    start_cell()


if __name__ == "__main__":
    main()
