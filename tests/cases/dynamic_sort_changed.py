# snakehead: mode=python
# A key function or an __lt__ that changes the list being sorted.
def grow(xs):
    def key(x):
        if len(xs) < 9:
            xs.append(100)
        return -x
    return key


def clear(xs):
    def key(x):
        xs.clear()
        return -x
    return key


def bad(x):
    if x == 2:
        raise KeyError("two")
    return x


def main():
    for make in [grow, clear]:
        xs = [3, 1, 2]
        try:
            xs.sort(key=make(xs))
            print("sorted", xs)
        except ValueError as e:
            print(e, xs)
    xs = [3, 1, 2]
    try:
        xs.sort(key=bad)
    except KeyError as e:
        print(repr(e), xs)
    xs.sort(reverse=True)
    print(xs, sorted(xs), sorted({2: 1, 1: 2}), sorted("bca", key=ord, reverse=True))


main()
