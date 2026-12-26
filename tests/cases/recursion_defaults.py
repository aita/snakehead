# snakehead: dynamic
"""Functions that pass a parameter with a default on to themselves: a None that no call replaces, a tuple that grows."""


def through(x, acc=None):
    if not x:
        return acc
    return through(x - 1, acc)


def grown(xs, acc=()):
    return acc if not xs else grown(xs[1:], acc + (xs[0] * 2,))


def swapped(x, a=None, b=None):
    if not x:
        return a is b
    return swapped(x - 1, b, a)


class Walk:
    def go(self, n, seen=None):
        return seen if n == 0 else self.go(n - 1, seen)


def main():
    print(through(3), grown([1, 2, 3]), grown("ab"), grown(()), swapped(3), swapped(3, 1), Walk().go(3))


if __name__ == "__main__":
    main()
