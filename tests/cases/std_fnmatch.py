# SPDX-License-Identifier: MIT
"""fnmatch: patterns matched, a list filtered, and CPython's text of the regular expression
(CPython's own tests of it are run by tests/cpython_lib_test.py)."""
import fnmatch


def main() -> None:
    names = ["main.py", "Main.py", "notes.txt", "a.b.c", ".hidden", "x[1].py", "é.py", "line\nbreak.py"]
    for pattern in ["*.py", "?.py", "[!a-m]*", "*.*.*", "[[]*", "x[[]1].py", "[]-a]*", "*", "", "**.t?t", "[z-a]*", "m[a"]:
        print(repr(pattern), [n for n in names if fnmatch.fnmatchcase(n, pattern)], repr(fnmatch.translate(pattern)))
    print(fnmatch.filter(names, "*.py"))
    print(fnmatch.filterfalse(names, "*.py"))
    print(fnmatch.fnmatch("main.py", "main.*"), fnmatch.fnmatchcase("main.py", "MAIN.*"))
    print(fnmatch.fnmatchcase("a" * 40 + "b", "*a" * 20 + "c"))


if __name__ == "__main__":
    main()
