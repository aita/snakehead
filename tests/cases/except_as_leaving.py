def f() -> None:
    e = 1
    try:
        raise ValueError("a")
    except KeyError as e:
        raise
    except ValueError:
        pass
    print(e)


def g() -> int:
    e = 2
    for i in range(3):
        try:
            print(int("x" if i == 1 else "1"))
        except ValueError as e:
            raise RuntimeError("r")
        print(e)
    return e


def h() -> int:
    e = 3
    for i in range(3):
        print(e)
        try:
            print(int("x" if i == 1 else "1"))
        except ValueError as e:
            break
    return 0


f()
try:
    g()
except RuntimeError as x:
    print(x)
print(h())
