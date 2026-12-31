"""[x] * n of the VM: x and n in their order, one list."""
def f(n: int) -> int:
    print("f", n)
    return n
class A:
    pass
class B:
    def __init__(self) -> None:
        self.xs: list[int] = [f(1)] * f(3)
print([f(7)] * f(3), f(2) * [f(5)], [1.5] * 2, [True] * 3, ["a"] * 0, [2**70] * 2, [[1]] * 2)
a = [[0] * 3] * 2
a[0][1] = 9
print(a, B().xs, [A()] * -1)
print(([0] * 1000)[-1], [(1, "x")] * 2, [{1: 2}] * 2)
x: list[float] = [1.0] * 2
print(x)
def g(k: int) -> None:
    try:
        ys = [1] * k
        print(len(ys))
    except (MemoryError, OverflowError) as e:
        print(type(e).__name__)
g(2**62); g(2**70); g(3)
total = 0
for i in range(200000):
    q = [str(i)] * 5
    total += len(q[4])
print(total)
