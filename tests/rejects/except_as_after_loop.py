# error: 9:11: e may be unbound here
def f() -> None:
    e = ValueError("first")
    for i in range(2):
        try:
            raise ValueError("b")
        except ValueError as e:
            pass
    print(e)


f()
