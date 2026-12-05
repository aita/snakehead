"""A bytearray grown through another name inside a loop over its length: range(len(ba)) is
read once, as in CPython, so the loop ends; and a call that grows one, beside a read of its
length (review)."""

BUFFER = bytearray(2)


def grow(ba: bytearray) -> int:
    other = ba
    n = 0
    for i in range(len(ba)):
        other += b"x"
        n += ba[i]
    return n


def main() -> None:
    ba = bytearray(b"abc")
    print(grow(ba), ba, len(ba))
    other = ba
    for _ in range(len(ba)):
        other *= 1
        other.append(33)
    print(ba)
    BUFFER.extend(b"zz")
    print(grow(BUFFER), len(BUFFER), BUFFER)


if __name__ == "__main__":
    main()
