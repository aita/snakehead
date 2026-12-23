# error: 10:11: e may be unbound here: the except clause at line 8 deletes its `as` name e at its end
def f() -> int:
    e = 3
    for i in range(3):
        print(e)
        try:
            print(int("x"))
        except ValueError as e:
            break
    print(e)
    return 0


f()
