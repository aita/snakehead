# SPDX-License-Identifier: MIT
# A loop over a bytearray that its body changes: CPython reads the length again at each step.
def main() -> None:
    a = bytearray(b"abcdef")
    seen: list[int] = []
    for x in a:
        seen.append(x)
        if x % 2 == 0 and len(a) < 12:
            a.append(x + 1)
        elif x == 99:
            a.pop()
    print(seen, a)
    for x in a:
        a.clear()
        print(x)
    b = bytearray(b"xyz")
    for x in b:
        b = bytearray(b"other")
        print(x, end=" ")
    print(b, [y + 1 for y in b], [y for y in b if y > 110])


main()
