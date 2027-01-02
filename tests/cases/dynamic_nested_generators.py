# snakehead: mode=python
# Generators made by a def inside a function: what they yield is inferred as a module's generator's is, and the ones of which
# it is not (sent values, a result, several types) are as before.


def numbers(n):
    def inner(m):
        for i in range(m):
            yield i * 2

    total = 0
    for x in inner(n):
        total += x
    return total


def captured(words, sep):
    def joined():
        for w in words:
            if w:
                yield w + sep

    return "".join(joined()), list(joined()), max(joined(), default="none")


class Tree:
    def __init__(self, value, below):
        self.value = value
        self.below = below

    def walk(self):
        def children():
            for t in self.below:
                yield t

        out = [self.value]
        for t in children():
            out.extend(t.walk())
        return out

    def deep(self, limit):
        def pick(k):
            yield self.value + k
            for t in self.below:
                if t.value < limit:
                    yield from t.deep(limit)

        return list(pick(1))


def two_types(flag):
    def gen(x):
        yield x
        yield x

    return list(gen(1)), list(gen("a")), list(gen(None if flag else 2.5))


def mixed():
    def gen():
        yield 1
        yield "two"
        yield None

    return [repr(x) for x in gen()]


def sent():
    def gen(n):
        while True:
            got = yield n
            if got is not None:
                n = got
            n += 1

    g = gen(1)
    out = [next(g), next(g), g.send(10), next(g)]
    g.close()
    return out


def closed(log):
    def gen(n):
        try:
            for i in range(n):
                yield i
        finally:
            log.append(n)

    g = gen(5)
    first = next(g)
    g.close()
    left = gen(1)
    return first, next(left), next(left, "end")


def thrown():
    def gen():
        try:
            yield 1
        except ValueError as e:
            yield len(str(e))

    g = gen()
    return next(g), g.throw(ValueError("four")), next(g, None)


def result():
    def gen(n):
        for i in range(n):
            yield i
        return n * 10

    def outer(n):
        r = yield from gen(n)
        yield r

    return list(outer(3))


def given_away(n):
    def gen():
        for i in range(n):
            yield i, str(i)

    return gen


def unused():
    def gen(q):
        yield q

    return 3


def inside(n):
    def outer(m):
        def inner(k):
            for i in range(k):
                yield i

        for j in range(m):
            for x in inner(j):
                yield x + j

    return sum(outer(n))


def big(n):
    def powers(k):
        x = 1
        for _ in range(k):
            yield x
            x *= 1000000007

    return sum(powers(n))


def fails(n):
    def gen():
        for i in range(n, -1, -1):
            yield 12 // i

    out = []
    try:
        for x in gen():
            out.append(x)
    except ZeroDivisionError as e:
        out.append(str(e))
    return out


def main():
    print(numbers(1000))
    print(captured(["a", "", "bc"], "-"), captured([], "+"))
    t = Tree(1, [Tree(2, [Tree(5, [])]), Tree(3, [])])
    print(t.walk(), t.deep(5))
    print(two_types(True), two_types(False))
    print(mixed())
    print(sent())
    log = []
    print(closed(log), log)
    print(thrown())
    print(result())
    make = given_away(3)
    print(list(make()), [b for a, b in make()], dict(make()))
    print(unused())
    print(inside(5))
    print(big(12))
    print(fails(4))


main()
