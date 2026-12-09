# error: 6:16: is_odd is a nested function defined after this closure is made: nested functions calling each other are not supported yet
def parity(n: int) -> bool:
    def is_even(k: int) -> bool:
        if k == 0:
            return True
        return is_odd(k - 1)

    def is_odd(k: int) -> bool:
        if k == 0:
            return False
        return is_even(k - 1)

    return is_even(n)


print(parity(10))
