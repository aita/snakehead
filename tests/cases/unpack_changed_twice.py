"""Names unpacked from a tuple and changed in place in a range() loop with a step for each block
(the loop's body is written twice)."""


def main() -> None:
    sets = [{1, 2}, {3}]
    n = len(sets)
    for i in range(n * 3):
        a, b = sets[i % n], sets[(i + 1) % n]
        a |= b
        b -= {i}
    print([sorted(s) for s in sets])


main()
