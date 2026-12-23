# error: 3:29: k may be used before it is assigned
def main(n: int) -> None:
    print(n < 1 < (k := 2), k)
