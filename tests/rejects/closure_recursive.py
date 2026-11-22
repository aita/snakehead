# error: 4:37: fact cannot call itself yet: a closure reads only variables assigned before it is made
def f() -> int:
    def fact(n: int) -> int:
        return 1 if n == 0 else n * fact(n - 1)
    return fact(5)
