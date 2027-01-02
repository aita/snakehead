# snakehead: mode=python
# ints beyond 64 bits as text and through the built-ins: print, str, repr, f-strings, %, format,
# containers, an exception's args, hex/oct/bin, round, truth and arithmetic


def t(name, f):
    try:
        print(name, f())
    except OverflowError as e:
        print(name, "OF", e)
a = 2**70
b = -(2**64)
def p():
    print(a)
    return 0
t("print", p)
t("str", lambda: str(a))
t("repr", lambda: repr(b))
t("f", lambda: f"{a} {b!r} {a:>30} {a:,} {a:x} {b:+d}")
t("list", lambda: [a, b])
t("tuple", lambda: (a, b))
t("dict", lambda: {a: b})
t("set", lambda: {a})
t("pct", lambda: "%d %s %x %r" % (a, b, a, b))
t("fmt", lambda: "{} {:d}".format(a, b))
t("truth", lambda: not a)
t("bool", lambda: bool(a))
t("abs", lambda: abs(b))
t("neg", lambda: -a)
t("add", lambda: a + 1)
t("mul", lambda: a * b)
t("div", lambda: a / 3)
t("fdiv", lambda: a // 7)
t("mod", lambda: b % 7)
t("divmod", lambda: divmod(a, 7))
t("pow", lambda: a ** 2)
t("shl", lambda: a << 3)
t("shr", lambda: a >> 3)
t("and", lambda: a & b)
t("inv", lambda: ~a)
t("int", lambda: int(a))
t("ints", lambda: int("1180591620717411303424"))
t("float", lambda: float(a))
t("round", lambda: round(a))
t("hex", lambda: hex(a))
t("bin", lambda: bin(b))
t("oct", lambda: oct(a))
t("hash", lambda: hash(a))
t("sum", lambda: sum([a, b, 1]))
t("max", lambda: max([1, a, b]))
t("min", lambda: min(1, a, b))
t("sorted", lambda: sorted([a, 1, b]))
xs = [1, a]
t("in", lambda: a in xs)
t("eq", lambda: a == 2**70)
t("dictget", lambda: {a: 1}[2**70])
t("isinst", lambda: isinstance(a, int))
t("pctf", lambda: "%d %i" % (1e25, -2.7))
t("round2", lambda: round(a, -5))
t("roundf", lambda: round(1e25))
t("roundf0", lambda: round(2.5))
t("hexb", lambda: hex(True))
def many():
    try:
        return len(str(10**5000))
    except ValueError as e:
        return str(e)
t("digits", many)
def manyp():
    try:
        return "%d" % 10**5000
    except (ValueError, TypeError) as e:
        return type(e).__name__
t("digitsp", manyp)
def exc():
    try:
        raise ValueError(a)
    except ValueError as e:
        return [str(e), repr(e)]
t("exc", exc)
def exc2():
    try:
        raise ValueError(a, b)
    except ValueError as e:
        return [str(e), repr(e)]
t("exc2", exc2)
