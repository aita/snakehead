# error: 11:20: unsupported operand types int | None and int
"""A test of a constant a subclass gives another value does not narrow the next read through the
object: use a local."""


class A:
    limit: int | None = 3

    def f(self) -> int:
        if self.limit is not None:
            return self.limit + 1
        return 0


class B(A):
    limit = None


print(A().f(), B().f())
