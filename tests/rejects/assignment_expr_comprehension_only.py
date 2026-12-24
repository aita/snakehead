# error: 3:50: y may be used before it is assigned
def main() -> None:
    print([y for x in range(3) if (y := x) > 1], y)
