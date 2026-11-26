# error: 3:9: reversed(range(...)) is supported only in a for loop
def main() -> None:
    r = reversed(range(3))
    print(next(r))
