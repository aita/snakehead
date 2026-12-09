"""print() writes each argument, separator and end as its own write, as CPython's stream does:
a lone surrogate on stderr is written as a backslash escape (CPython's backslashreplace
there); on stdout (strict) the write that holds it raises UnicodeEncodeError, at its position in
that piece, after the earlier pieces went out."""
import sys


def main() -> None:
    print("x", chr(0xD800), "y" + chr(0xDFFF), file=sys.stderr)
    print("a", "b", sep="-", end="!\n")
    print("ab", "c" + chr(0xD800))


main()
