"""str(e), repr(e) and what shows e, where its args hold an int past 4300 digits: the ValueError comes before
what follows."""


def after(s: str) -> int:
    print("after", len(s))
    return len(s)


def quiet(e: Exception) -> str:
    return str(e)


def show(e: Exception) -> None:
    for k in range(6):
        try:
            if k == 0:
                s = str(e)
                after(s)
            elif k == 1:
                after(repr(e))
            elif k == 2:
                print(f"{e} {after('a')}")
            elif k == 3:
                print(e, after("b"))
            elif k == 4:
                x = quiet(e)
                after(x)
            else:
                d = {str(e): 1}
                after(str(len(d)))
        except ValueError:
            print(k, "ValueError")


show(ValueError(1, 2))
show(ValueError(10**5000))
show(KeyError(10**5000, "a"))
show(OSError(2, "No such file", "a"))
