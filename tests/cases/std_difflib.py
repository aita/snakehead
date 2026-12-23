# SPDX-License-Identifier: MIT
"""difflib from typed code: opcodes and matches of their types, and the deltas as strs (CPython's
own tests of it are run by tests/cpython_lib_test.py)."""
import difflib


def main() -> None:
    s = difflib.SequenceMatcher(None, "private Thread currentThread;", "private volatile Thread currentThread;")
    print(round(s.ratio(), 3), s.quick_ratio() >= s.ratio(), s.real_quick_ratio() >= s.quick_ratio())
    for tag, i1, i2, j1, j2 in s.get_opcodes():
        print(tag, i1, i2, j1, j2)
    for block in s.get_matching_blocks():
        print(block, block.a + block.size)
    longest = s.find_longest_match(0, 5)
    print(longest.size, longest)
    print(difflib.get_close_matches("appel", ["ape", "apple", "peach", "puppy"]))
    a = "one\ntwo\nthree\n".splitlines(keepends=True)
    b = "ore\ntree\nemu\n".splitlines(keepends=True)
    delta: list[str] = list(difflib.ndiff(a, b))
    print("".join(delta), end="")
    print("".join(difflib.restore(delta, 1)), end="")
    for line in difflib.unified_diff(a, b, "before", "after", n=1):
        print(line, end="")
    print("".join(list(difflib.context_diff(a, b, "x", "y"))), end="")
    print(difflib.HtmlDiff(wrapcolumn=20).make_table(a, b, "x", "y", context=True, numlines=1))
    print(len(difflib.HtmlDiff().make_file(["é\n"], ["e\n"], charset="us-ascii")))


if __name__ == "__main__":
    main()
