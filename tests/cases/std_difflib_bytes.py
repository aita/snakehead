# snakehead: mode=python
# difflib.diff_bytes: unified and context diffs of lines of bytes, against CPython.
import difflib

A = [b"one\n", b"two\n", b"caf\xc3\xa9\n", b"\xff\x00\n", b"same\n"]
B = [b"one\n", b"2\n", b"caf\xc3\xa9\n", b"\xfe\x00\n", b"same\n", b"new\n"]
for line in difflib.diff_bytes(difflib.unified_diff, A, B, b"a.txt", b"b\xff.txt", b"then", b"now"):
    print(line)
for line in difflib.diff_bytes(difflib.context_diff, A, B, lineterm=b""):
    print(line)
