# error: 5:15: e may be unbound here
def f() -> None:
    e = ValueError("first")
    for i in range(2):
        print(e)
        try:
            raise ValueError("b")
        except ValueError as e:
            pass


f()
