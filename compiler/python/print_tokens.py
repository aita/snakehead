# SPDX-License-Identifier: MIT
"""Prints programs' tokens as the port of the lexer (lexer.py) finds them, in the form of
compiler/ocaml/tests/tokens/tokens.ml, to compare with the OCaml lexer's (tests/lexer_test.py).

    print_tokens.py LIST

LIST: lines of `SOURCE OUTPUT`. A source is text whose characters are the program's bytes (code points 0 to 255),
so that one that is not UTF-8 can be read too."""

from __future__ import annotations

import sys
from time import perf_counter

from base.hostio import read_text, write_text
from syntax.lexer import Comment, FieldPart, LexError, Literal, Part, Token, tokenize_with_trivia


def place(line: int, col: int, end_line: int, end_col: int) -> str:
    return f"{line}:{col}-{end_line}:{end_col}"


def show_tokens(toks: list[Token], out: list[str]) -> None:
    for t in toks:
        at = place(t.line, t.col, t.end_line, t.end_col)
        if t.kind == "FSTRING":
            out.append(f"{t.kind} {at} [")
            show_parts(t.parts, out)
            out.append("]")
        elif t.what == "float":
            text = t.text.decode("ascii")
            out.append(f"{t.kind} {at} {t.what} {text} {float(text):.17e}")
        elif t.what == "imag":
            out.append(f"{t.kind} {at} {t.what} {float(t.text.decode('ascii')):.17e}")
        elif t.kind == "STRING":
            out.append(f"{t.kind} {at} {t.what} {t.text.hex()}")
        else:
            out.append(f"{t.kind} {at} {t.what} {t.text.decode('ascii')}")


def show_parts(parts: list[Part], out: list[str]) -> None:
    for p in parts:
        match p:
            case Literal(text):
                out.append(f"text {text.hex()}")
            case FieldPart(tokens, _, conversion, spec):
                out.append(f"field {conversion} (")
                show_tokens(tokens, out)
                if spec is not None:
                    out.append("spec")
                    show_parts(spec, out)
                out.append(")")


def show_comment(c: Comment) -> str:
    return f"comment {place(c.line, c.col, c.end_line, c.end_col)} {c.text.hex()}"


def main() -> None:
    if len(sys.argv) != 2:
        print("usage: print_tokens.py LIST")
        sys.exit(2)
    files = 0
    count = 0
    seconds = 0.0
    for job in read_text(sys.argv[1]).splitlines():
        path, _, to = job.partition(" ")
        src = read_text(path).encode("latin-1")
        out: list[str] = []
        start = perf_counter()
        try:
            toks, comments = tokenize_with_trivia(src)
            seconds += perf_counter() - start
            count += len(toks)
            show_tokens(toks, out)
            for c in comments:
                out.append(show_comment(c))
        except LexError as e:
            out.append(f"error {place(e.line, e.col, e.end_line, e.end_col)} {e.text}")
        out.append("")
        write_text(to, "\n".join(out))
        files += 1
    print(f"{files} files, {count} tokens in {seconds:.3f} s")


if __name__ == "__main__":
    main()
