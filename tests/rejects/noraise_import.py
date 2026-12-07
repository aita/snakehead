# error: 2:2: @noraise needs `from snakehead import noraise`
@noraise
def f(x: int) -> int:
    return x
