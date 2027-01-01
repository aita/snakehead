# snakehead: mode=python
# A StopIteration of map()'s or filter()'s function ends a loop over it; a later step goes on.
def f(x):
    if x % 3 == 0:
        raise StopIteration(x, "why")
    if x == 8:
        raise StopIteration
    return x * 10


def keep(x):
    return f(x) != 10


def gen():
    try:
        for i in range(1, 13):
            yield i
    finally:
        print("closed")


def drain(it):
    for _ in range(16):
        try:
            print(next(it), end=" ")
        except StopIteration as e:
            print(repr(e), end=" ")
    print()


def main():
    drain(map(f, gen()))
    drain(filter(keep, gen()))
    drain(map(f, [1, 2, 3, 4, 5]))
    m = map(f, [1, 2, 3, 4, 5, 6, 7])
    print(list(m), list(m), list(m), next(m, -1))
    m = map(f, [1, 2, 3, 4, 5, 6, 7])
    for v in m:
        print(v)
    print(next(m, -1), next(m, -1), next(m, -1))
    print(sum(map(f, [1, 2, 3, 4])), 20 in map(f, [3, 2]))
    k = filter(keep, [1, 2, 3, 4, 6, 7])
    print(list(k), list(k), list(k))


main()
