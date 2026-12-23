# SPDX-License-Identifier: MIT
# Nested ranges whose bounds may be past 64 bits: at each level, small or not.
def up(a: int, b: int, c: int) -> list[int]:
    out: list[int] = []
    for i in range(a, a + 2):
        for j in range(b, b + 3):
            for k in range(c, c + 2):
                out.append(i * 100 + j * 10 + k)
            out.append(j)
    return out


def down(a: int, b: int, c: int) -> list[int]:
    out: list[int] = []
    for i in reversed(range(a, a + 2)):
        for j in range(b, b - 3, -1):
            if j % 5 == 4:
                continue
            for k in reversed(range(c, c + 3)):
                if k % 3 == 0:
                    break
                out.append(i - j + k)
        out.append(i)
    return out


def main() -> None:
    values = [0, 5, 2**63 - 2, 2**63, -(2**63) - 1, 10**30]
    for a in values:
        for b in values:
            for c in values:
                print(sum(up(a, b, c)), down(a, b, c)[:4], len(down(a, b, c)))


main()
