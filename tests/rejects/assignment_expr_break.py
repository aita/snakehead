# error: 8:11: q may be used before it is assigned
def main(xs: list[int]) -> None:
    while (x := xs.pop()) > 3 or (z := x) > 1:
        print(x)
    print(z)
    while xs and (q := xs.pop()):
        break
    print(q)
