# snakehead: mode=python
# A loop whose copy for ints within a bound stops before its end: what is left goes on from the names as they are, those that
# nothing reads after the loop too. And names of the program's that are also what the compiler calls its temporaries
def rounds(b, n, k, t):
    i = 0
    while i < n:
        b[i] = (b[i] + 1) & 255
        t += i * k * 5 + (k >> 2) - (i & 7) + t * k
        i += 1
    return b.hex()


for k in [2**24, True, 2**40, 3]:
    print(rounds(bytearray(6), 6, k, 1))


def every_other(b, n, k, t, u):
    i = 0
    j = 1.5
    while i < n:
        b[i] = (b[i] + 1) & 255
        if i & 1:
            u += t * 3 - k
        t = t * k + i * 5 - (u & 7)
        j += 0.5
        b[i] ^= int(j) & 1
        i += 1
    return b.hex()


for k in (2, 2**20, 2**62, -(2**31)):
    print(every_other(bytearray(9), 9, k, 1, k))


def one(xs, part_operand, n):
    i = 0
    t = 0
    while i < n:
        a = abs(xs[i]) or part_operand * 2
        t += a * 3 + i * 5 - (a & 7)
        i += 1
    return t, a


def two(n, g, h):
    i = 0
    t = 0
    while i < n:
        a = (g.lower() or h.lower()) + (h.upper() or g.upper())
        t += i * 5 + (i & 7) * 3 - (t & 3)
        i += 1
    return t, a


print(one([1, 0, -3, 0], 21, 4), two(5, "", "xY"), two(5, "aB", ""))
