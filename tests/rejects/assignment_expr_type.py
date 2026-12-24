# error: 3:12: expected int, got str
def main(x: int) -> None:
    print((x := "a"))
