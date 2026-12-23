def g() -> int:
    e = 2
    for i in range(3):
        print(e)
        try:
            print(int("x" if i == 1 else "1"))
        except ValueError as e:
            raise RuntimeError("r")
    return 0


def h() -> int:
    e = 3
    for i in range(3):
        print(e)
        try:
            print(int("x" if i == 1 else "1"))
        except ValueError as e:
            break
    return 0


try:
    g()
except RuntimeError as x:
    print(x)
print(h())
