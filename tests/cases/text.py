"""str beyond the first slice: case and class methods on ASCII text, padding (zfill,
center, ljust, rjust), rfind and index, iterating a str by code points, and f-string format
specs ([[fill]align][sign][#][0][width][,|_][.precision][type]) for ints, floats, strs and
bools. The last line indexes past the end of a str (IndexError)."""
import sys


def main() -> None:
    s = "Hello, World 42"
    print(s.upper(), s.lower(), s.swapcase(), "hello wORLD".capitalize(), "the quick-brown fox".title())
    print("123".isdigit(), "12a".isdigit(), "".isdigit(), "abc".isalpha(), "ab1".isalnum(), "a b".isalnum())
    print("ABC1".isupper(), "AbC".isupper(), "123".isupper(), "abc!".islower(), " \t\n".isspace(), "".isspace())
    print("héllo".isascii(), "hello".isascii(), "　".isspace(), "5".isdecimal(), "7".isnumeric())
    print("42".zfill(5), "-42".zfill(6), "abc".zfill(2), repr("ab".center(7)), repr("ab".center(6, "*")))
    print(repr("ab".center(5)), repr("abc".center(6)), repr("x".ljust(4, "-")), repr("x".rjust(3)))
    print("banana".rfind("an"), "banana".rfind("z"), "banana".index("na"), "banana".rindex("a"))
    letters: list[str] = []
    for ch in "añb":
        letters.append(ch + "!")
    print(letters, len(letters))
    n = 1234567
    x = -3.14159
    print(f"[{n:>10}] [{n:<10}] [{n:^11}] [{n:,}] [{n:_}] [{n:+}] [{-n: }] [{n:010}] [{-n:010}]")
    print(f"[{255:x}] [{255:#X}] [{255:o}] [{255:#b}] [{255:_b}] [{65:c}] [{n:e}] [{n:.2%}]")
    print(f"[{x:.2f}] [{x:10.3f}] [{x:<10.1f}] [{x:+.0f}] [{x:e}] [{x:.3E}] [{x:g}] [{1e20:g}] [{0.000012345:g}]")
    print(f"[{x}] [{x:12}] [{2.0:.3}] [{1234.5:.3}] [{0.5:%}] [{1234567.891:,.2f}] [{-0.0:.1f}] [{float('inf'):F}]")
    print(f"[{'ab':>5}] [{'ab':*^7}] [{'abcdef':.3}] [{'ab':<4}|] [{True:>5}] [{False:d}] [{True}]")
    print(f"[{'x':é^5}] [{12:=+6}] [{3.5:08.2f}] [{-7:#06x}]")
    print(s[len(sys.argv) + 100])


if __name__ == "__main__":
    main()
