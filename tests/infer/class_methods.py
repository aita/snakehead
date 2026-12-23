"""Class and static methods without hints: a generator one, whose body runs in a function of its
own, reads `cls` too."""

from collections.abc import Iterator  # noqa: F401 (the hint inference writes names it)


class Counter:
    def __init__(self, start):
        self.start = self.clamp(start)

    @staticmethod
    def clamp(n):
        return n if n > 0 else 0

    @classmethod
    def size(cls):
        return len(cls.__name__)

    @classmethod
    def named(cls, n):
        for i in range(n):
            yield f"{cls.__name__}{i}"
            yield str(cls(i).start)


class Sub(Counter):
    pass


def main():
    print(Counter(-3).start, Counter.size(), Sub.size(), Counter.clamp(4))
    print([v for v in Counter.named(2)], [v for v in Sub.named(2)])


if __name__ == "__main__":
    main()
