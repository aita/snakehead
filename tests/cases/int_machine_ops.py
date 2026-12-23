"""// % << >> ** on machine integers (C9b, docs/design/integers.md 2.7): where I2 proves the
operands and the result 64-bit, the compiler computes them as std::int64_t
(snakehead::floordiv64, mod64, lshift64, rshift64, pow64), with Python's floor, the sign of the
divisor for %, and shift counts past 63. A divisor or a count that may be zero or negative
keeps its ZeroDivisionError and ValueError (the tested form).
"""


def floors() -> int:
    # every sign of the operands, a remainder and none
    total = 0
    for a in range(-7, 8):
        for b in range(-3, 4):
            if b != 0:
                total = total * 3 + a // b + 7 * (a % b)
                total %= 1000003
    return total


def by_constant() -> int:
    # a constant divisor: the value form, nothing to test
    total = 0
    for i in range(-50, 50):
        total += i // 4 - i % 4 + (i % -3) * 5 + i // -6
    return total


def hashing(s: str) -> int:
    # a string hash, kept in 32 bits by %: a 64-bit value throughout (ord's is [0, 0x10FFFF])
    h = 0
    for c in s:
        h = (h * 31 + ord(c)) % 4294967291
    return h


def shifts() -> int:
    total = 0
    for a in range(-5, 6):
        for n in range(0, 70, 3):
            total += (a >> n) + (n << 2) + ((a & 15) << (n % 40) >> 5)
    return total


def powers() -> int:
    # a constant exponent: proven 64-bit, squared on unsigned words; up to the edges of 64 bits
    total = 0
    for a in range(-2000, 2001, 7):
        total += a**0 + a**1 + a**2 - a**3 + a**5 // 1000 + (a % 7) ** 10
    for k in range(3037000490, 3037000500):
        total ^= k**2
    for m in range(-2097152, -2097148):
        total ^= m**3
    return total


def divide(a: int, b: int) -> int:
    # an operand whose range is not proven: tagged, as before
    return a // b + a % b


def zero(n: int) -> str:
    out = ""
    for b in range(-1, 2):
        for a in range(n):
            try:
                out += str(a // b) + str(a % b) + ","
            except ZeroDivisionError:
                out += "z,"
    return out


def negative_count(n: int) -> str:
    out = ""
    for c in range(-2, 2):
        for a in range(n):
            try:
                out += str(a << c) + str(a >> c) + ","
            except ValueError:
                out += "v,"
    return out


def updates(n: int) -> str:
    # v //= x, %=, >>= of a 64-bit local (rule 3: %= gives a range whatever v is, //= and >>=
    # move it toward 0): on machine integers, x proven too or not (a parameter: on
    # snakehead::Int, 10**30 included); zero and a negative count still raise. v <<= x never
    # has a range.
    out = ""
    for a in range(1, 40):
        h = a * 1000
        h //= 7
        h %= 97
        h >>= 1
        h //= a
        out += str(h) + " "
    p = 12345
    p //= abs(n) + 1
    out += str(p) + " "
    r = 12345
    r //= n
    out += str(r) + " "
    q = 3
    q <<= n % 60
    out += str(q) + " "
    m = 12345
    m %= n
    out += str(m) + " "
    for b in range(-1, 1):
        g = 100
        g >>= 0
        try:
            g //= b
            out += str(g) + " "
        except ZeroDivisionError:
            out += "z "
        try:
            g >>= b
            out += str(g) + " "
        except ValueError:
            out += "v "
    return out


def main() -> None:
    print(floors())
    print(by_constant())
    print(hashing("the quick brown fox jumps over the lazy dog" * 3))
    print(shifts())
    print(powers())
    print(divide(-(2**70), 7), divide(10**30, -(10**15) - 3))
    print(zero(3))
    print(negative_count(3))
    print(updates(10**30))
    print(updates(-17))


main()
