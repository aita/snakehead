# error: 4:11: sorted() of a list[tuple[float, int]] is not supported yet
def main() -> None:
    # without a key as with key=lambda k: k: CPython compares tuples with == first, which a nan fails
    print(sorted([(1.5, 2), (0.5, 3)]))
