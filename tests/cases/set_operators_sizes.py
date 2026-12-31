# The results of operators on sets, made in one allocation, have CPython's order.
# a | b, a & b, a - b and a ^ b of sets of many sizes, whose elements lie as in CPython: in tables that grew one element at a
# time, in ones made for their size, and in ones with places that were given back.


def mixed(text: str, total: int) -> int:
    return hash(f"{total} {text}")   # (of a seed that the tests set)


SIZES = [0, 1, 2, 4, 5, 6, 18, 19, 20, 51, 76, 77, 78, 307, 308]


def numbers(n: int, start: int, step: int, form: int) -> set[int]:
    out: set[int] = set()
    if form == 0:
        out = set(range(start, start + n * step, step))
    else:
        for i in range(n):
            out.add(start + i * step)
    if form == 2:
        for i in range(0, n, 3):
            out.discard(start + i * step)
        for i in range(0, n, 9):
            out.add(-1 - i)
    return out


def words(n: int, start: int, step: int) -> set[str]:
    out: set[str] = set()
    for i in range(n):
        out.add(f"w{start + i * step}")
    return out


def pairs(n: int, start: int, step: int) -> set[tuple[int, str]]:
    out: set[tuple[int, str]] = set()
    for i in range(n):
        out.add((start + i * step, "x"))
    return out


def both(n: int, start: int, step: int) -> set[int | str]:
    out: set[int | str] = set()
    for i in range(n):
        if i % 3 == 0:
            out.add(f"{start + i * step}")
        else:
            out.add(start + i * step)
    return out


def main() -> None:
    for form in range(3):
        for n in SIZES:
            total = 0
            for k, m in enumerate(SIZES):
                start, step = [(0, 1), (n // 2, 1), (4096, 1), (3, 64), (-2, 1 << 33)][(k + n) % 5]
                a = numbers(n, 0, 1, form)
                b = numbers(m, start, step, (form + m) % 3)
                total = mixed(f"{a | b}{a & b}{a - b}{a ^ b}{b | a}{b & a}{b - a}", total)
                x = frozenset(a)
                y = frozenset(b)
                total = mixed(f"{x | y}{x & y}{x - y}", total)
                kept = a
                a |= b
                total = mixed(f"{kept}", total)
                a &= b
                total = mixed(f"{kept}", total)
            print(form, n, total)
    for n in SIZES[:13]:
        total = 0
        for k, m in enumerate(SIZES[:13]):
            for start, step in [((n // 2, 1), (n, 2))[(k + n) % 2]]:
                s = words(n, 0, 1)
                t = words(m, start, step)
                total = mixed(f"{s | t}{s & t}{s - t}{t & s}", total)
                p = pairs(n, 0, 1)
                q = pairs(m, start, step)
                total = mixed(f"{p | q}{p & q}{p - q}{q & p}", total)
                u = both(n, 0, 1)
                v = both(m, start, step)
                total = mixed(f"{u | v}{u & v}{u - v}{v & u}", total)
        print("others", n, total)


main()
