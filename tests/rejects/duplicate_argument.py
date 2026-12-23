# error: 2:15: duplicate argument 'a' in function definition
def f(a: int, a: int) -> None:
    print(a)


f(1, 2)
