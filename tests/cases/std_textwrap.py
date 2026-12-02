"""textwrap's dedent and indent from snakehead's standard modules (stdlib/), against CPython's."""

import textwrap


def main() -> None:
    print(repr(textwrap.dedent("    a\n      b\n    c\n")))
    print(repr(textwrap.dedent("  x\n\n  y")), repr(textwrap.dedent("\ta\n\tb")), repr(textwrap.dedent("  a\n\tb")))
    print(repr(textwrap.dedent("   \n  a\n    \n  b  ")), repr(textwrap.dedent("")), repr(textwrap.dedent("no indent\n  here")))
    print(repr(textwrap.dedent("\t  a\n\t    b\n\t c")), repr(textwrap.dedent("  same\n  same")))
    print(repr(textwrap.indent("a\nb\n\n  \nc", "> ")), repr(textwrap.indent("a\r\nb", "+")))
    print(repr(textwrap.indent("one\ntwo\nthree", "# ", lambda line: line.startswith("t"))), repr(textwrap.indent("", "x")))
    print(repr(textwrap.indent("x\n", "", lambda line: True)), repr(textwrap.indent("  \n\t\n", "-", lambda line: True)))


if __name__ == "__main__":
    main()
