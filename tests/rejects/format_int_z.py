# error: 3:15: format spec "z": negative zero coercion (z) not allowed in integer format specifier
def f(n: int) -> str:
    return f"{n:z}"
