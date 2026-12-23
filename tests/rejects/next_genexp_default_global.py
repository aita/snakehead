# error: 13:38: next() of a generator expression with a default that a function assigns (total, global or nonlocal) is not supported with this iterable, which CPython evaluates before the default: assign the iterable to a variable first
total = 0


def items() -> list[int]:
    global total
    total += 1
    return []


def main() -> None:
    # CPython prints 1: items() has run when total is read
    print(next((x for x in items()), total))


main()
