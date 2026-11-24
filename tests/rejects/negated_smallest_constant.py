# error: 3:9: constant expression overflows 64 bits
def f() -> int:
    x = -(-9223372036854775807 - 1)
    return x
