# error: 3:14: a set is iterated through sorted(s)
def f(s: set[int]) -> None:
    for x in s:
        print(x)
