"""An | or a ^ of two values below a power of two, and not negative, is below it too (docs/design/relations.md,
section 2): what is proven at the edges, and what is not."""


def crc(data: bytes, table: list[int]) -> int:
    if len(table) != 256:
        return -1
    c = 0xFFFFFFFF
    for b in data:
        c = table[(c ^ b) & 0xFF] ^ (c >> 8)  # proven by the mask
    return c


def pearson(data: bytes, table: bytes) -> int:
    if len(table) != 256:
        return -1
    h = 0
    for b in data:
        h = table[h ^ b]  # proven: two bytes
    return h


def both(a: bytes, b: bytes, table: list[int]) -> int:
    if len(a) == 0 or len(b) == 0 or len(table) < 256:
        return -1
    return table[a[0] | b[0]] + table[a[0] ^ 255]  # proven


def edge(i: int, j: int) -> int:
    t = [0] * 8
    if 0 <= i <= 7 and 0 <= j <= 4:
        return t[i ^ j] + t[i | j]  # proven: 7 is below 8
    return -1


def past(i: int, j: int) -> int:
    t = [0] * 8
    if 0 <= i <= 8 and 0 <= j <= 7:
        try:
            return t[i ^ j]  # kept: 8 ^ 0 is 8
        except IndexError:
            return -2
    return -1


def short(i: int, j: int) -> int:
    t = [0] * 7
    if 0 <= i <= 4 and 0 <= j <= 3:
        try:
            return t[i ^ j]  # kept: 4 ^ 3 is 7
        except IndexError:
            return -2
    return -1


def negative(i: int, j: int) -> int:
    t = [0] * 8
    if -8 <= i <= 7 and 0 <= j <= 7:
        return t[i ^ j]  # kept: it may count from the end
    return -1


def none(i: int, j: int) -> int:
    t = [5]
    if 0 <= i <= 0 and 0 <= j <= 0:
        return t[i ^ j] + t[i | j]  # proven: 0 and 0 give 0
    return -1


def masked(i: int, j: int) -> int:
    t = [1] * 16
    n = (i & 7) | (j & 8)
    return t[n] + t[(i & 15) ^ 9]  # proven


def grown(xs: list[int]) -> int:
    t = [0] * 64
    h = 0
    for x in xs:
        h ^= x & 63
        t[h] += 1  # proven: h stays below 64 at every pass
    return h


def main() -> None:
    table = [i * 7 % 256 for i in range(256)]
    small = bytes([i * 5 % 256 for i in range(256)])
    print(crc(b"abc", table), pearson(b"abc", small), both(b"\xff", b"\x01", table))
    print(edge(7, 4), past(8, 0), past(8, 7), short(4, 3), short(1, 2), negative(-8, 7), none(0, 0), masked(-3, 8), grown([1, 200, -7]))


if __name__ == "__main__":
    main()
