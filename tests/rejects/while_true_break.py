# error: 8:12: x may be used before it is assigned
def f(k: int) -> int:
    while True:
        if k > 3:
            break
        x = k
        k += 1
    return x
