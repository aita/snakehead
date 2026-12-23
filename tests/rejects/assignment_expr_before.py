# error: 3:11: x may be used before it is assigned
def main() -> None:
    print(x + (x := 1))
