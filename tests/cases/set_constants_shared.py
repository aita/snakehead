"""Equal set constants of a module are one object in CPython, whose order each of them shows."""


def f() -> None:
    print({17, 9, 1}, {9, 1, 17})


def g() -> None:
    def h() -> None:
        print({33, 1, 65})

    print({1, 33, 65})
    h()
    print({4, 68, 100}, [{8, 72, 136} for _ in range(1)], {136, 72, 8})


k: list[int] = list(map(lambda x: len({x, 0}) + len({100, 4, 68}), [1]))
print(k, {4, 68, 100})
print({1, 9, 17})
f()
g()
print({1, 33, 65}, {2 - 1, 17, 9})
print({40, 8, 1 + 23}, {8, 24, 40})


class C:
    def m(self) -> str:
        return str({135, 71, 7})


print(C().m(), {71, 7, 135})
print(3 in {3, 11, 19}, {19, 11, 3})
for q in ({5, 13, 21}, {21, 13, 5}):
    print(q)
# of equal elements the first is kept, the others are no part of the constant
print({0.0, -0.0, 1.0}, {-0.0, 0.0, 1.0}, {1.0, 0.0, 0.0})
# folded ones
print(
    {2**3, 16, 0},
    {16, 8, 0},
    {1 << 3, 0, 16},
    {17 // 2, 16, 0},
    {40 % 32, 16, 0},
    {8 | 0, 0, 16},
    {24 ^ 16, 24 & 16, 0},
)
print({-7 // 2, -7 % 4, 12}, {12, 1, -4}, {(1, 9)[1], 17, 1}, {1, 17, 9})
print({1 / 2, 8.0, 16.0}, {16.0, 8.0, 0.5}, {2.0**3, 0.5, 16.0}, {2**-1, 16.0, 8.0})
print({"a" + "b", "c", "d"}, {"d", "c", "ab"})
print({33, 1, 65, 33, 1}, {1, 33, 65}, {65, 65, 1, 33})
print({1, 33, 65, 2**62}, {2**62, 65, 33, 1})
print({2**70, 16, 8}, {8, 16, 2**70}, {2**127, 16, 8}, {8, 16, 2**127})
