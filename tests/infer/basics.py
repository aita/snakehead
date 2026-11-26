"""Functions without hints: parameters from their calls, returns from their bodies,
defaults, recursion."""


def add(a, b):
    return a + b


def scale(x, k=2):
    return x * k


def fact(n):
    if n <= 1:
        return 1
    return n * fact(n - 1)


def describe(name, count):
    return f"{name}: {count}"


def mean(xs):
    total = 0.0
    for x in xs:
        total += x
    return total / len(xs)


def greet(name, punctuation="!"):
    print("hello, " + name + punctuation)


def main():
    print(add(1, 2))
    print(scale(1.5))
    print(scale(2.0, 3))
    print(fact(10))
    print(describe("apples", 3))
    print(mean([1.0, 2.0, 4.5]))
    greet("snakehead")
    greet("world", "?")


if __name__ == "__main__":
    main()
