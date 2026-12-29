# SPDX-License-Identifier: MIT
from __future__ import annotations

import sys
from time import perf_counter

from ocaml_rt import Cons, Nil, read_file
from syntax import ast, diag, lexer, parser

FIELDS: list[list[lexer.Tok]] = []


def field(src: bytes, start: int, stop: int, line: int, bol: int) -> ast.Expr:
    toks = lexer.tokenize_expr(field, src, start, stop, line, bol)
    FIELDS.append(toks)
    return ast.Expr(ast.Name(str(len(FIELDS) - 1).encode()), ast.no_loc)


def shown(t: parser.Token) -> tuple[str, str, str]:
    match t:
        case parser.NAME(s):
            return ("NAME", "", s.decode())
        case parser.NUMBER(ast.Int(s)):
            return ("NUMBER", "int", s.decode())
        case parser.NUMBER(ast.Float(f, s)):
            return ("NUMBER", "float", f"{s.decode()} {f:.17e}")
        case parser.NUMBER(ast.Imag(f)):
            return ("NUMBER", "imag", f"{f:.17e}")
        case parser.STRING(ast.Str(s)):
            return ("STRING", "str", s.hex())
        case parser.STRING(ast.Bytes(s)):
            return ("STRING", "bytes", s.hex())
        case parser.AUGASSIGN(o):
            return ("AUGASSIGN", o.name, "")
        case parser.NEWLINE():
            return ("NEWLINE", "", "")
        case parser.INDENT():
            return ("INDENT", "", "")
        case parser.DEDENT():
            return ("DEDENT", "", "")
        case parser.EOF():
            return ("EOF", "", "")
        case parser.FALSE():
            return ("FALSE", "", "")
        case parser.NONE():
            return ("NONE", "", "")
        case parser.TRUE():
            return ("TRUE", "", "")
        case parser.AND():
            return ("AND", "", "")
        case parser.AS():
            return ("AS", "", "")
        case parser.ASSERT():
            return ("ASSERT", "", "")
        case parser.ASYNC():
            return ("ASYNC", "", "")
        case parser.AWAIT():
            return ("AWAIT", "", "")
        case parser.BREAK():
            return ("BREAK", "", "")
        case parser.CLASS():
            return ("CLASS", "", "")
        case parser.CONTINUE():
            return ("CONTINUE", "", "")
        case parser.DEF():
            return ("DEF", "", "")
        case parser.DEL():
            return ("DEL", "", "")
        case parser.ELIF():
            return ("ELIF", "", "")
        case parser.ELSE():
            return ("ELSE", "", "")
        case parser.EXCEPT():
            return ("EXCEPT", "", "")
        case parser.FINALLY():
            return ("FINALLY", "", "")
        case parser.FOR():
            return ("FOR", "", "")
        case parser.FROM():
            return ("FROM", "", "")
        case parser.GLOBAL():
            return ("GLOBAL", "", "")
        case parser.IF():
            return ("IF", "", "")
        case parser.IMPORT():
            return ("IMPORT", "", "")
        case parser.IN():
            return ("IN", "", "")
        case parser.IS():
            return ("IS", "", "")
        case parser.LAMBDA():
            return ("LAMBDA", "", "")
        case parser.NONLOCAL():
            return ("NONLOCAL", "", "")
        case parser.NOT():
            return ("NOT", "", "")
        case parser.OR():
            return ("OR", "", "")
        case parser.PASS():
            return ("PASS", "", "")
        case parser.RAISE():
            return ("RAISE", "", "")
        case parser.RETURN():
            return ("RETURN", "", "")
        case parser.TRY():
            return ("TRY", "", "")
        case parser.WHILE():
            return ("WHILE", "", "")
        case parser.WITH():
            return ("WITH", "", "")
        case parser.YIELD():
            return ("YIELD", "", "")
        case parser.MATCH():
            return ("MATCH", "", "")
        case parser.CASE():
            return ("CASE", "", "")
        case parser.TYPE():
            return ("TYPE", "", "")
        case parser.LPAR():
            return ("LPAR", "", "")
        case parser.RPAR():
            return ("RPAR", "", "")
        case parser.LSQB():
            return ("LSQB", "", "")
        case parser.RSQB():
            return ("RSQB", "", "")
        case parser.LBRACE():
            return ("LBRACE", "", "")
        case parser.RBRACE():
            return ("RBRACE", "", "")
        case parser.COMMA():
            return ("COMMA", "", "")
        case parser.COLON():
            return ("COLON", "", "")
        case parser.SEMI():
            return ("SEMI", "", "")
        case parser.DOT():
            return ("DOT", "", "")
        case parser.EQUAL():
            return ("EQUAL", "", "")
        case parser.ARROW():
            return ("ARROW", "", "")
        case parser.ELLIPSIS():
            return ("ELLIPSIS", "", "")
        case parser.AT():
            return ("AT", "", "")
        case parser.COLONEQUAL():
            return ("COLONEQUAL", "", "")
        case parser.PLUS():
            return ("PLUS", "", "")
        case parser.MINUS():
            return ("MINUS", "", "")
        case parser.STAR():
            return ("STAR", "", "")
        case parser.SLASH():
            return ("SLASH", "", "")
        case parser.DSLASH():
            return ("DSLASH", "", "")
        case parser.PERCENT():
            return ("PERCENT", "", "")
        case parser.DSTAR():
            return ("DSTAR", "", "")
        case parser.TILDE():
            return ("TILDE", "", "")
        case parser.AMPER():
            return ("AMPER", "", "")
        case parser.VBAR():
            return ("VBAR", "", "")
        case parser.CIRCUMFLEX():
            return ("CIRCUMFLEX", "", "")
        case parser.LSHIFT():
            return ("LSHIFT", "", "")
        case parser.RSHIFT():
            return ("RSHIFT", "", "")
        case parser.LESS():
            return ("LESS", "", "")
        case parser.GREATER():
            return ("GREATER", "", "")
        case parser.LESSEQ():
            return ("LESSEQ", "", "")
        case parser.GREATEREQ():
            return ("GREATEREQ", "", "")
        case parser.EQEQ():
            return ("EQEQ", "", "")
        case parser.NOTEQ():
            return ("NOTEQ", "", "")
        case _:
            raise ValueError("a token")


def place(l: ast.Loc) -> str:
    return f"{l.line}:{l.col}-{l.end_line}:{l.end_col}"


def show(out: list[str], toks: list[lexer.Tok]) -> None:
    for t in toks:
        at = place(lexer.loc_of(t.s, t.e))
        k = t.t
        if isinstance(k, parser.FSTRING):
            out.append(f"FSTRING {at} [")
            parts(out, k.a0)
            out.append("]")
        else:
            name, what, text = shown(k)
            out.append(f"{name} {at} {what} {text}")


def parts(out: list[str], ps: Cons[ast.Expr] | Nil) -> None:
    while isinstance(ps, Cons):
        d = ps.head.desc
        if isinstance(d, ast.Constant):
            c = d.a0
            if isinstance(c, ast.Str):
                out.append(f"text {c.a0.hex()}")
        elif isinstance(d, ast.FormattedValue):
            x = d.a0.desc
            out.append(f"field {d.a1} (")
            if isinstance(x, ast.Name):
                show(out, FIELDS[int(x.a0.decode())])
            spec = d.a2
            if spec is not None:
                j = spec.v.desc
                if isinstance(j, ast.JoinedStr):
                    out.append("spec")
                    parts(out, j.a0)
            out.append(")")
        ps = ps.tail


def main() -> None:
    sys.setrecursionlimit(100_000)
    files = 0
    count = 0
    seconds = 0.0
    for job in read_file(sys.argv[1].encode()).decode().splitlines():
        path, _, to = job.partition(" ")
        src = read_file(path.encode())
        out: list[str] = []
        FIELDS.clear()
        start = perf_counter()
        try:
            toks, comments = lexer.tokenize_with_trivia(field, src)
            seconds += perf_counter() - start
            count += len(toks)
            show(out, toks)
            while isinstance(comments, Cons):
                c = comments.head
                out.append(f"comment {place(lexer.loc_of(c.cs, c.ce))} {c.ctext.hex()}")
                comments = comments.tail
        except diag.Error as e:
            out.append(f"error {place(e.a0)} {e.a1.decode()}")
        out.append("")
        with open(to, "wb") as f:
            f.write("\n".join(out).encode())
        files += 1
    print(f"{files} files, {count} tokens in {seconds:.3f} s")


main()
