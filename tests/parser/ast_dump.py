# SPDX-License-Identifier: MIT
"""The normalised dump of CPython's `ast` that `snakehead parse --dump` must reproduce.

    python tests/parser/ast_dump.py FILE
    python tests/parser/ast_dump.py --batch LIST

With --batch, every file LIST names (one path a line, UTF-8) is dumped, a line each, in order;
a file CPython cannot parse gets an empty line (and its traceback on stderr). `snakehead check`
dumps all the files of a program so, in one process.

The whole module on one line, in a form both sides can print exactly:

- a node is `Name@line:col-end_line:end_col(field=value, ...)`, every field in `_fields`
  order; nodes without a location (comprehension, withitem, arguments) have no `@...`;
- dropped: `ctx`, `type_comment`, `kind`, `type_params` when empty, `is_async`, and the locations of
  the pieces inside an f-string (the `Constant` and `FormattedValue` parts and a format
  spec's `JoinedStr`; the expressions inside keep theirs);
- a string is in double quotes, with printable ASCII as is (except the double quote and
  the backslash) and every other byte of its UTF-8 form as `\\xHH`;
- a float is the 64 bits of the double, as `float:` and 16 hex digits.
"""
from __future__ import annotations

import ast
import struct
import sys
import traceback

DROPPED = {"ctx", "type_comment", "kind", "type_params", "is_async"}
SPECIAL = {ord('"'), ord("\\")}


def text(s: str) -> str:
    out = []
    for b in s.encode("utf-8", "surrogatepass"):
        if 0x20 <= b < 0x7F and b not in SPECIAL:
            out.append(chr(b))
        else:
            out.append(f"\\x{b:02X}")
    return '"' + "".join(out) + '"'


def value(v: object) -> str:
    if isinstance(v, ast.AST):
        return node(v)
    if isinstance(v, list):
        return "[" + ", ".join(value(x) for x in v) + "]"
    if v is None or v is Ellipsis or isinstance(v, bool):
        return repr(v)
    if isinstance(v, int):
        return str(v)
    if isinstance(v, float):
        return "float:" + struct.pack(">d", v).hex().upper()
    if isinstance(v, complex):
        return "complex:" + struct.pack(">d", v.imag).hex().upper()
    if isinstance(v, str):
        return text(v)
    if isinstance(v, bytes):
        return "b" + text(v.decode("latin-1"))
    raise TypeError(type(v))


def node(n: ast.AST, in_fstring: bool = False) -> str:
    name = type(n).__name__
    loc = ""
    if hasattr(n, "lineno") and not in_fstring:
        loc = f"@{n.lineno}:{n.col_offset}-{n.end_lineno}:{n.end_col_offset}"
    fields = []
    for f in n._fields:
        v = getattr(n, f, None)
        if f in DROPPED and not (f == "type_params" and v):
            continue
        if isinstance(n, ast.JoinedStr) and f == "values":
            fields.append(f"{f}=[" + ", ".join(node(x, True) for x in v) + "]")
        elif isinstance(n, ast.FormattedValue) and f == "format_spec":
            fields.append(f"{f}=" + (node(v, True) if v is not None else "None"))
        else:
            fields.append(f"{f}={value(v)}")
    return f"{name}{loc}(" + ", ".join(fields) + ")"


def dump(path: str) -> str:
    with open(path, "rb") as f:
        source = f.read()
    return node(ast.parse(source, filename=path))


def main() -> None:
    if len(sys.argv) == 3 and sys.argv[1] == "--batch":
        # (the paths are separated by "\n" alone: str.splitlines() would also split a path at
        # U+2028, U+0085 or a form feed, and text mode would turn a "\r" into "\n")
        with open(sys.argv[2], encoding="utf-8", errors="surrogateescape", newline="\n") as f:
            paths = f.read().split("\n")
        if paths and paths[-1] == "":
            paths.pop()
        for path in paths:
            try:
                line = dump(path)
            except Exception:
                traceback.print_exc()
                line = ""
            sys.stdout.buffer.write((line + "\n").encode("ascii"))
        return
    sys.stdout.buffer.write((dump(sys.argv[1]) + "\n").encode("ascii"))


if __name__ == "__main__":
    main()
