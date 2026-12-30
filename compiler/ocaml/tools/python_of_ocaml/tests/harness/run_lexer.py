# SPDX-License-Identifier: MIT
from __future__ import annotations

import sys
from time import perf_counter

from ocaml_rt import Cons, Nil, list_length, read_file
from syntax import ast, diag, lexer, token

FIELDS: list[list[lexer.Tok]] = []


def field(src: bytes, start: int, stop: int, line: int, bol: int) -> ast.Expr:
    toks = lexer.tokenize_expr(field, src, start, stop, line, bol)
    FIELDS.append(lexer.named(toks))
    return ast.Expr(ast.Name(str(len(FIELDS) - 1).encode()), ast.no_loc)


def shown(t: token.T) -> tuple[str, str, str]:
    match t:
        case token.NAME(s):
            return ("NAME", "", s.decode())
        case token.NUMBER(ast.Int(s)):
            return ("NUMBER", "int", s.decode())
        case token.NUMBER(ast.Float(f, s)):
            return ("NUMBER", "float", f"{s.decode()} {f:.17e}")
        case token.NUMBER(ast.Imag(f)):
            return ("NUMBER", "imag", f"{f:.17e}")
        case token.STRING(ast.Str(s)):
            return ("STRING", "str", s.hex())
        case token.STRING(ast.Bytes(s)):
            return ("STRING", "bytes", s.hex())
        case token.AUGASSIGN(o):
            return ("AUGASSIGN", o.name, "")
        case token.NEWLINE():
            return ("NEWLINE", "", "")
        case token.INDENT():
            return ("INDENT", "", "")
        case token.DEDENT():
            return ("DEDENT", "", "")
        case token.EOF():
            return ("EOF", "", "")
        case token.FALSE():
            return ("FALSE", "", "")
        case token.NONE():
            return ("NONE", "", "")
        case token.TRUE():
            return ("TRUE", "", "")
        case token.AND():
            return ("AND", "", "")
        case token.AS():
            return ("AS", "", "")
        case token.ASSERT():
            return ("ASSERT", "", "")
        case token.ASYNC():
            return ("ASYNC", "", "")
        case token.AWAIT():
            return ("AWAIT", "", "")
        case token.BREAK():
            return ("BREAK", "", "")
        case token.CLASS():
            return ("CLASS", "", "")
        case token.CONTINUE():
            return ("CONTINUE", "", "")
        case token.DEF():
            return ("DEF", "", "")
        case token.DEL():
            return ("DEL", "", "")
        case token.ELIF():
            return ("ELIF", "", "")
        case token.ELSE():
            return ("ELSE", "", "")
        case token.EXCEPT():
            return ("EXCEPT", "", "")
        case token.FINALLY():
            return ("FINALLY", "", "")
        case token.FOR():
            return ("FOR", "", "")
        case token.FROM():
            return ("FROM", "", "")
        case token.GLOBAL():
            return ("GLOBAL", "", "")
        case token.IF():
            return ("IF", "", "")
        case token.IMPORT():
            return ("IMPORT", "", "")
        case token.IN():
            return ("IN", "", "")
        case token.IS():
            return ("IS", "", "")
        case token.LAMBDA():
            return ("LAMBDA", "", "")
        case token.NONLOCAL():
            return ("NONLOCAL", "", "")
        case token.NOT():
            return ("NOT", "", "")
        case token.OR():
            return ("OR", "", "")
        case token.PASS():
            return ("PASS", "", "")
        case token.RAISE():
            return ("RAISE", "", "")
        case token.RETURN():
            return ("RETURN", "", "")
        case token.TRY():
            return ("TRY", "", "")
        case token.WHILE():
            return ("WHILE", "", "")
        case token.WITH():
            return ("WITH", "", "")
        case token.YIELD():
            return ("YIELD", "", "")
        case token.MATCH():
            return ("MATCH", "", "")
        case token.CASE():
            return ("CASE", "", "")
        case token.TYPE():
            return ("TYPE", "", "")
        case token.LPAR():
            return ("LPAR", "", "")
        case token.RPAR():
            return ("RPAR", "", "")
        case token.LSQB():
            return ("LSQB", "", "")
        case token.RSQB():
            return ("RSQB", "", "")
        case token.LBRACE():
            return ("LBRACE", "", "")
        case token.RBRACE():
            return ("RBRACE", "", "")
        case token.COMMA():
            return ("COMMA", "", "")
        case token.COLON():
            return ("COLON", "", "")
        case token.SEMI():
            return ("SEMI", "", "")
        case token.DOT():
            return ("DOT", "", "")
        case token.EQUAL():
            return ("EQUAL", "", "")
        case token.ARROW():
            return ("ARROW", "", "")
        case token.ELLIPSIS():
            return ("ELLIPSIS", "", "")
        case token.AT():
            return ("AT", "", "")
        case token.COLONEQUAL():
            return ("COLONEQUAL", "", "")
        case token.PLUS():
            return ("PLUS", "", "")
        case token.MINUS():
            return ("MINUS", "", "")
        case token.STAR():
            return ("STAR", "", "")
        case token.SLASH():
            return ("SLASH", "", "")
        case token.DSLASH():
            return ("DSLASH", "", "")
        case token.PERCENT():
            return ("PERCENT", "", "")
        case token.DSTAR():
            return ("DSTAR", "", "")
        case token.TILDE():
            return ("TILDE", "", "")
        case token.AMPER():
            return ("AMPER", "", "")
        case token.VBAR():
            return ("VBAR", "", "")
        case token.CIRCUMFLEX():
            return ("CIRCUMFLEX", "", "")
        case token.LSHIFT():
            return ("LSHIFT", "", "")
        case token.RSHIFT():
            return ("RSHIFT", "", "")
        case token.LESS():
            return ("LESS", "", "")
        case token.GREATER():
            return ("GREATER", "", "")
        case token.LESSEQ():
            return ("LESSEQ", "", "")
        case token.GREATEREQ():
            return ("GREATEREQ", "", "")
        case token.EQEQ():
            return ("EQEQ", "", "")
        case token.NOTEQ():
            return ("NOTEQ", "", "")
        case _:
            raise ValueError("a token")


def place(l: ast.Loc) -> str:
    return f"{l.line}:{l.col}-{l.end_line}:{l.end_col}"


def show(out: list[str], toks: list[lexer.Tok]) -> None:
    for t in toks:
        at = place(lexer.loc_of(t.s, t.e))
        k = t.t
        if isinstance(k, token.FSTRING):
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
            count += list_length(toks)
            show(out, lexer.named(toks))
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
