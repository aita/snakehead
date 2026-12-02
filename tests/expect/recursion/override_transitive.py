# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""Recursion through a call that dispatches to an override of an override."""


class A:
    def f(self, n: int) -> int:
        return 0


class B(A):
    def f(self, n: int) -> int:
        return 1


class C(B):
    def f(self, n: int) -> int:
        a: A = self
        if n <= 0:
            return 0
        return a.f(n - 1) + 1


def main() -> None:
    print(C().f(10000000))


if __name__ == "__main__":
    main()
