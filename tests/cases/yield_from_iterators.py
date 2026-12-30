from collections.abc import Generator, Iterator


def outer[T](g: Iterator[T]) -> Generator[T, None, None]:
    yield from g


def gen() -> Iterator[int]:
    yield 1
    yield 2
    yield 3


def looped(g: Iterator[int]) -> int:
    for x in outer(g):
        break
    return next(g, -1)


def closed(g: Iterator[int]) -> int:
    o = outer(g)
    next(o)
    o.close()
    return next(g, -1)


def thrown(g: Iterator[int]) -> int:
    o = outer(g)
    next(o)
    try:
        o.throw(ValueError("v"))
    except ValueError as e:
        print("ValueError", e, end=" ")
    return next(g, -1)


def one(k: int) -> Iterator[int]:
    match k:
        case 0:
            return iter([1, 2, 3])
        case 1:
            return map(lambda x: x * 2, [1, 2, 3])
        case 2:
            return map(lambda x: x * 2, gen())
        case 3:
            return reversed([1, 2, 3])
        case 4:
            return filter(None, [1, 2, 3])
        case 5:
            return iter({1: "a", 2: "b"}.keys())
        case _:
            return gen()


for k in range(7):
    print(k, looped(one(k)), closed(one(k)), thrown(one(k)))
pairs = zip([1, 2], ["a", "b"])
for p in outer(pairs):
    break
print(next(pairs))
numbered = enumerate(["a", "b"])
for p in outer(numbered):
    break
print(next(numbered))
source = gen()
doubled = map(lambda x: x * 2, source)
for x in outer(doubled):
    break
print(next(doubled), next(source))
try:
    for x in outer(one(0)):
        raise KeyError(x)
except KeyError as e:
    print("KeyError", e)
