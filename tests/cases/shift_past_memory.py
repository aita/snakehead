"""A shift by a count that no memory has room for: MemoryError, and OverflowError past 64 bits."""


def f(n: int, k: int) -> int:
    if k == 0:
        return (5 << n) & 7
    if k == 1:
        return 5 << n
    if k == 2:
        return 0 << n
    if k == 3:
        return -5 << n
    if k == 4:
        power: int = 2 ** n
        return power
    return 5 >> n


for n in [2**62, 2**63, 2**70, 2**45]:
    for k in range(6):
        if k == 4 or k == 0:
            continue
        try:
            print(n, k, f(n, k))
        except (MemoryError, OverflowError) as e:
            print(n, k, type(e).__name__)
