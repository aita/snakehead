# hash() of numbers, texts, bytes, tuples and frozensets: CPython's values (a str's and a bytes' under
# PYTHONHASHSEED=0, which the tests set).


def numbers() -> None:
    for n in [0, 1, -1, -2, 2**31, 2**61 - 2, 2**61 - 1, 2**61, 1 - 2**61, -(2**61), 2**62, 2**63 - 1, -(2**63), 2**64, -(2**200), 10**40]:
        print(hash(n))
    for x in [0.0, -0.0, 1.0, -1.0, -2.0, 0.5, -0.1, 3.14, 1e16, 2.0**61, -(2.0**61), 2.0**62 + 2.0**12, 1e300, -1e-300, 5e-324, 2.2250738585072014e-308]:
        print(hash(x), hash(-x))
    x = 1.0
    y = 1.0
    for i in range(1000):
        x *= 2.0
        y /= 2.0
        if i % 7 == 0:
            print(hash(x), hash(y * 3.0))
    print(hash(float("inf")), hash(float("-inf")), hash(True), hash(12345678901.0) == hash(12345678901))


def texts() -> None:
    # every length around a word, of one, two and four bytes a code point
    for unit in ["a", "é", "aé", "漢", "a漢", "😀", "aé漢😀", "ÿ", "Ā", "\uffff", "\U00010000", "\x00", "\x7f"]:
        for n in [0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 40]:
            s = unit * n
            print(hash(s), hash(s.encode("utf-8")))


def groups() -> None:
    print(hash((1, 2)), hash((-1, 0)), hash((1.5, "a", True)), hash((1, (2, 3))), hash(("", "é", 0)))
    print(hash(frozenset([1, 2, 3])), hash(frozenset(["a", "é"])), hash(frozenset([0])), hash(frozenset([-1, 2**61])))
    seen = {(i, str(i)): i for i in range(50)}
    print(sum(hash(k) % 1000 for k in seen))


numbers()
texts()
groups()
