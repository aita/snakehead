# error: 2:7: cannot assign to __debug__
def f(__debug__: int) -> int:
    return 1


print(f(1))
