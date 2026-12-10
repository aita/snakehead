# error: 4:16: before the enclosing function assigns it
def outer(flag: bool) -> int:
    def h() -> int:
        return z * 2

    if flag:
        z = 21
        return h()
    return -1


print(outer(True))
