"""Functions called with several types become generic (PEP 695 type parameters): bare where
the body allows any type, constrained where it needs the types it was called with."""


def add(a, b):
    return a + b


def first(xs):
    return xs[0]


def last_two(xs):
    return [xs[-2], xs[-1]]


def half(x):
    return x / 2


def show(label, value):
    print(label, value)


def biggest(xs):
    best = xs[0]
    for x in xs:
        if x > best:
            best = x
    return best


def main():
    print(add(1, 2))
    print(add("sp", "rat"))
    print(add(1.5, 2.25))
    print(first([3, 4]))
    print(first(["a", "b"]))
    print(last_two([1, 2, 3]))
    print(last_two(["x", "y", "z"]))
    print(half(7.0))
    print(half(3.0))
    show("int", 1)
    show("str", "s")
    print(biggest([3, 9, 2]))
    print(biggest(["pear", "apple"]))


if __name__ == "__main__":
    main()
