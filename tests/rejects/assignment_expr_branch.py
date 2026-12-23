# error: 4:14: k may be used before it is assigned
def main(n: int) -> None:
    f = 0 if n else (k := 1)
    print(f, k)
