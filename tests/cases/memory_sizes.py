"""SPEC.md 4.3's memory rule: the two catchable cases (below 2**60 bytes a request the heap cannot
hold is the fatal error, tests/expect/memory). CPython's own size check raises
OverflowError (a str or bytes repeated past 2**63 - 1); a single request above 2**60 bytes, as
64-bit CPython would ask for them, raises MemoryError (with no message) on every machine. Sizes
near the 64-bit wrap (4 * 2**62 is 0 modulo 2**64) are refused, not wrapped."""
from snakehead.pragma import noraise


@noraise
def small_repeats() -> int:
    # a literal times a small constant count raises nothing (effects), so @noraise accepts it
    row = [0.5] * 4
    return len(row) + len("-" * 3) + len(2 * b"ab")


def show(what: str, e: Exception) -> None:
    print(what, type(e).__name__, repr(str(e)))


def lists(n: int) -> None:
    try:
        print(len([0] * n))
    except MemoryError as e:
        show("[0] * n", e)
    try:
        print(len([0, 0] * (2 * n)))
    except MemoryError as e:
        show("[0, 0] * 2n", e)
    try:
        print(len(n * [1.5]))
    except MemoryError as e:
        show("n * [1.5]", e)
    xs = [1, 2, 3]
    try:
        xs *= n
    except MemoryError as e:
        show("xs *= n", e)
    print(xs)
    words = ["a", "b"]
    try:
        print(len(words * 2**61))   # 2**62 elements: 2**65 bytes, wrapping to 0 in 64 bits
    except MemoryError as e:
        show("words * 2**61", e)
    empty = [5] * 0   # (not `[]`: an empty list needs a hint, and tests/infer_roundtrip strips them)
    print(len(empty * n), len([7] * -n))


def strs(n: int) -> None:   # n bytes of a str: n is above 2**60
    try:
        print(len("a" * n))
    except MemoryError as e:
        show("'a' * n", e)
    try:
        print(len("abcd" * 2**62))   # 2**64 code points: past CPython's check
    except OverflowError as e:
        show("'abcd' * 2**62", e)
    try:
        print(len("abc" * 3074457345618258603))   # just past 2**63 - 1 code points
    except OverflowError as e:
        show("'abc' * (2**63 // 3 + 1)", e)
    try:
        print(len("abc" * 3074457345618258602))   # 2**63 - 2: fits the check, too large to allocate
    except MemoryError as e:
        show("'abc' * (2**63 // 3)", e)
    try:
        print(len("é" * 2**61))   # 1 byte a code point in CPython: 2**61 bytes
    except MemoryError as e:
        show("'\\u00e9' * 2**61", e)
    try:
        print(len("\U0001f600" * 2**59))   # 4 bytes a code point: 2**61 bytes
    except MemoryError as e:
        show("emoji * 2**59", e)
    s = "xy"
    try:
        s *= 2**62
    except OverflowError as e:
        show("s *= 2**62", e)
    print(s, "" * n == "")


def byte_seqs(n: int) -> None:   # n is above 2**60
    try:
        print(len(b"a" * n))
    except MemoryError as e:
        show("b'a' * n", e)
    try:
        print(len(b"ab" * 2**62))
    except OverflowError as e:
        show("b'ab' * 2**62", e)
    try:
        print(len(bytearray(b"ab") * 2**62))
    except MemoryError as e:
        show("bytearray(b'ab') * 2**62", e)
    ba = bytearray(b"xyz")
    try:
        ba *= n
    except MemoryError as e:
        show("ba *= n", e)
    print(ba, b"" * n == b"")
    try:
        print(len(bytes(n)))
    except MemoryError as e:
        show("bytes(n)", e)
    try:
        print(len(bytes(9223372036854775807)))
    except OverflowError as e:
        show("bytes(2**63 - 1)", e)
    try:
        print(len(bytearray(9223372036854775807)))
    except MemoryError as e:
        show("bytearray(2**63 - 1)", e)


def main() -> None:
    print(small_repeats())
    n = 10**18   # 8 * 10**18 bytes as list elements (10**18 bytes of a str is below 2**60)
    lists(n)
    strs(2**61)
    byte_seqs(2**61)


if __name__ == "__main__":
    main()
