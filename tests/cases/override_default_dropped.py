# An override that drops its base's default (mypy rejects the override; Snakehead accepts it as
# CPython does): a call through the base type that leaves the argument out raises CPython's
# TypeError when the object is of the override's class (owner; SPEC.md 8.1 item
# 27, which mypy.ini cites).
class A:
    def g(self, x: float = 1.5, *, k: int = 2) -> float:
        return x + k


class D(A):
    def g(self, x: float, *, k: int) -> float:
        return -x - k


def main() -> None:
    a: A = A()
    print(a.g())
    d: A = D()
    print(d.g(3.0, k=1))
    try:
        print(d.g(k=1))
    except TypeError as e:
        print("TypeError:", e)
    try:
        print(d.g(2.0))
    except TypeError as e:
        print("TypeError:", e)
    try:
        print(d.g())
    except TypeError as e:
        print("TypeError:", e)
    d.g(4.0)


main()
