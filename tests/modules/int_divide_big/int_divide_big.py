"""Division and gcd of large integers: the schoolbook division and, past CPython's threshold (a
divisor of more than 300 digits, a quotient of more than 150), the recursive one; Lehmer's gcd;
both signs, exact multiples, remainders of b - 1, powers of two around the digit size."""
import math

M = 1000000007
state = 12345


def rnd(bits: int) -> int:
    # a number of exactly that many bits, from an LCG
    global state
    x = 1
    got = 1
    while got < bits:
        state = (state * 6364136223846793005 + 1442695040888963407) % (2**64)
        take = min(32, bits - got)
        x = (x << take) | (state >> (64 - take))
        got += take
    return x


def check(a: int, b: int) -> int:
    q, r = divmod(a, b)
    assert q * b + r == a and 0 <= r < abs(b) or (b < 0 and b < r <= 0)
    return (q % M) * 31 + (r % M) + (a // b - q) + (a % b - r)


def main() -> None:
    total = 0
    sizes = [(9100, 9100), (9100 * 2, 9100), (9030 + 4500, 9030), (20000, 9031), (50000, 12000), (100000, 30000),
             (256909, 128455), (300000, 9500), (64000, 32000), (40000, 39000), (9000, 4000), (200000, 100000)]
    for abits, bbits in sizes:
        for _ in range(2):
            a = rnd(abits)
            b = rnd(bbits)
            total = (total + check(a, b) + check(-a, b) + check(a, -b) + check(-a, -b)) % M
            total = (total + check(a * b, b) + check(a * b + b - 1, b) + check(a * b - 1, b)) % M
    for k in [9001, 9030, 12345, 40000, 100000]:
        p = 2**k
        total = (total + check(p * p, p - 1) + check(p * p - 1, p - 1) + check(p**3 + 7, p + 1) + check(p**2 + 5, p)) % M
    print("div", total)
    g = 0
    for abits, bbits in sizes:
        a = rnd(abits)
        b = rnd(bbits)
        c = rnd(3000)
        g = (g * 7 + math.gcd(a, b) + math.gcd(a * c, b * c) % M + math.gcd(-a * c, b * c * c) % M) % M
        g = (g + math.gcd(a, 0) % M + math.gcd(0, -b) % M + math.gcd(a, a) % M + math.gcd(a * 2**100, b * 2**77) % M) % M
    print("gcd", g, math.gcd(), math.gcd(-12, 18), math.gcd(-(2**63), 0), math.gcd(2**70, 2**65 * 3), math.gcd(7, 0, -21, 14))
    print(math.lcm(2**70, 3**50, 6) % M, math.lcm(-4, 6), math.lcm(0, 5))


main()
