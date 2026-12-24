# SPDX-License-Identifier: MIT
# min() and max() of an empty list, of each kind of element and with a key: the ValueError.
def main() -> None:
    i: list[int] = []
    f: list[float] = []
    s: list[str] = []
    t: list[tuple[int, str]] = []
    for k in range(10):
        try:
            if k == 0:
                print(min(i))
            elif k == 1:
                print(max(f))
            elif k == 2:
                print(min(s))
            elif k == 3:
                print(max(t))
            elif k == 4:
                print(min(i, key=lambda x: -x))
            elif k == 5:
                print(max(f, key=lambda x: str(x)))
            elif k == 6:
                print(min(s, key=len))
            elif k == 7:
                print(max(t, key=lambda x: (x[1], x[0])))
            elif k == 8:
                print(min(t, key=lambda x: x[0]))
            else:
                print(min(i, default=3), max(s, default="none"), min(i, key=lambda x: x, default=4))
        except ValueError as e:
            print(k, e)


main()
