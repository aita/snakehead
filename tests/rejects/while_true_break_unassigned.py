# error: 12:12: x may be used before it is assigned
# (one break comes before the assignment)


def f(n: int) -> int:
    while True:
        if n < 5:
            break
        x = n
        if n < 9:
            break
    return x


print(f(6))
