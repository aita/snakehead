# SPDX-License-Identifier: MIT
# An operand that raises stops the ones after it: what they do is not seen, whatever raises.
LOG: list[str] = []


def tick(s: str) -> int:
    LOG.append(s)
    return len(LOG)


def show(a: float, b: float, c: float) -> str:
    return f"{a} {b} {c}"


def strs(a: str, b: str) -> str:
    return a + b


def attempt(k: int, n: int, z: int, xs: list[int], s: str, d: dict[str, int], b: bytes) -> str:
    if k == 0: return show(xs[n % 100], tick("a"), 1)
    if k == 1: return show(tick("a"), xs[n % 100], tick("b"))
    if k == 2: return show(n * 1.5, tick("a"), 1)
    if k == 3: return show(tick("a"), n / 2, tick("b"))
    if k == 4: return str(n * 0.5 + tick("a"))
    if k == 5: return str(tick("a") + 1 // z + tick("b"))
    if k == 6: return show(1 % z, tick("a"), 1)
    if k == 7: return str([d["zz"], tick("a")])
    if k == 8: return str((tick("a"), d["zz"], tick("b")))
    if k == 9: return strs(s[n % 100], str(tick("a")))
    if k == 10: return strs(str(tick("a")), s[n % 100])
    if k == 11: return str({tick("a"): xs[90], tick("b"): 1})
    if k == 12: return show(float(s), tick("a"), 1)
    if k == 13: return show(int(s), tick("a"), 1)
    if k == 14: return strs(chr(n), str(tick("a")))
    if k == 15: return show(1 << (z - 1), tick("a"), 1)
    if k == 16: return show(b[50], tick("a"), 1)
    if k == 17: return show(xs.index(77), tick("a"), 1)
    if k == 18: return show(min([x for x in xs if x > 9]), tick("a"), 1)
    if k == 19: return show(xs.pop(50), tick("a"), 1)
    if k == 20: return strs(s * n, str(tick("a")))
    if k == 21: return show(2.0 ** 5000, tick("a"), 1)
    if k == 22: return show(1.5 / z, tick("a"), 1)
    if k == 23: return f"{xs[90]} {tick('a')}"
    if k == 24: return f"{tick('a')} {n / 3} {tick('b')}"
    if k == 25: return str(xs[90] < tick("a"))
    if k == 26: return str(tick("a") < xs[90] < tick("b"))
    if k == 27: return str(max(xs[90], tick("a")))
    if k == 28: return strs(f"{n:c}", str(tick("a")))
    if k == 29: return strs(b"\xff".decode(), str(tick("a")))
    if k == 30: return strs(s.split("")[0], str(tick("a")))
    if k == 31: return str(xs[tick("a"):z:z]) + str(tick("b"))
    if k == 32: return show(round(n * 1.0), tick("a"), 1)
    if k == 33: return str([n * 1.5, float(tick("a"))])
    if k == 34: return str(pow(3, -1, z) + tick("a"))
    if k == 35: return str(sum([1.5], n * 1.0) + tick("a"))
    if k == 36: return str(-(n / 2) - tick("a"))
    if k == 37: return str(divmod(5, z)[0] + tick("a"))
    if k == 38: return strs("%d" % xs[90], str(tick("a")))
    if k == 39: return strs(s.center(n), str(tick("a")))
    return "?"


def main() -> None:
    for k in range(40):
        LOG.clear()
        try:
            r = attempt(k, 10**400 + 99, 0, [1, 2], "abc", {"a": 1}, b"xy")
        except (ValueError, IndexError, KeyError, OverflowError, ZeroDivisionError, MemoryError) as e:
            r = type(e).__name__
        print(k, r[:60], LOG)


main()
