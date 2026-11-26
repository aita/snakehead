"""Closures and lambdas without hints: a lambda bound to a name, a function passed as an
argument, a nested function closing over a local, a counter with nonlocal."""


def apply(x, f):
    return f(x)


def compose(x, f, g):
    return g(f(x))


def make_counter(start):
    count = start

    def step(by):
        nonlocal count
        count += by
        return count

    return step(1) + step(2)


def scaled(xs, k):
    def times(x):
        return x * k

    return [times(x) for x in xs]


def twice(x):
    return x * 2


def main():
    double = lambda n: n * 2
    print(double(21))
    print(apply(5, twice))
    print(apply("hi", lambda s: s + "!"))
    print(compose(10, twice, lambda v: v + 1))
    print(make_counter(10))
    print(scaled([1, 2, 3], 3))


if __name__ == "__main__":
    main()
