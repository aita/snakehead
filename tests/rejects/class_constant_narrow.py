# error: 10:20: unsupported operand types int | None and int
"""A test of a class constant read through an object does not narrow the next read: use a local."""


class A:
    limit: int | None = 3

    def f(self) -> int:
        if self.limit is not None:
            return self.limit + 1
        return 0


print(A().f())
