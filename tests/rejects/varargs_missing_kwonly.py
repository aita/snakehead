# error: 7:11: missing keyword-only argument width
def window(*, width: int, height: int = 2) -> int:
    return width * height


def main() -> None:
    print(window(height=3))
