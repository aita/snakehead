# SPDX-License-Identifier: MIT
# Ints small, about the word's limit and past 64 bits in every container and built-in.
def attempt(k: int, a: int) -> None:
    xs = [a, 3, -a, a + 1, 3]
    s = {a, 3, a + 1}
    d: dict[int, int] = {a: a, 3: a + 1}
    if k == 0: print(sum(xs))
    elif k == 1: print(sorted(xs), min(xs), max(xs))
    elif k == 2: print(xs.index(a), xs.count(a), xs.count(3), a in xs)
    elif k == 3: print(a in s, len(s), a + 2 in s, sorted(s))
    elif k == 4: print(d[a], d.get(a + 1), d.get(3), d)
    elif k == 5:
        xs.sort(reverse=True)
        print(xs)
    elif k == 6: print(sorted(xs, key=lambda x: -x), min(xs, key=lambda x: x % 7))
    elif k == 7:
        xs.remove(a)
        xs.append(a * a)
        print(xs, xs == [a], xs < [a], xs[::-1])
    elif k == 8: print(len(set(xs)), sorted({x * 2 for x in xs}))
    elif k == 9: print([x // 2 for x in xs], sum([a, a], a))
    elif k == 10:
        del d[a]
        d[a + 5] = 1
        d[a + 5] += a
        print(d, list(d.items()), sum(d.values()))
    elif k == 11:
        t = (a, 1)
        u = {t: a}
        print(u[(a, 1)], t < (a, 2), hash(t) == hash((a, 1)), t)
    elif k == 12:
        s.discard(a)
        s.add(a * 3)
        print(sorted(s | {a}), sorted(s & {a * 3}), sorted(s - {3}))
    elif k == 13: print(max(a, 3), min(a, 3), abs(-a), a.bit_length())
    elif k == 14: print(f"{a:x} {a:>40} {a:,}", "%d %x" % (a, abs(a)), str(a), repr(a), int(str(a)) == a)
    elif k == 15:
        x: int | None = a
        print(x is not None and x > 5, x)
    elif k == 16: print(bool(a), not a, a != 0 and a > 0, float(a), a / 3, a // 3.0, a % 3.0)
    elif k == 17: print([i for i in range(a, a + 3)], [i for i in range(a + 5, a, -2)])
    elif k == 18: print(divmod(a, 7), pow(a, 3, 1000), pow(3, abs(a), a) if a > 0 else 0, a**2, a << 3, a >> 60)
    elif k == 19:
        for i, v in enumerate(xs, a):
            print(i, v)


def main() -> None:
    for a in (5, 2**62, -(2**62) - 1, 2**64 + 7, -(2**100)):
        for k in range(20):
            try:
                attempt(k, a)
            except (OverflowError, ValueError, MemoryError, KeyError) as e:
                print(k, a, type(e).__name__, e)


main()
