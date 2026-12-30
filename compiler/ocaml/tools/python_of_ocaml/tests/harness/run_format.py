# SPDX-License-Identifier: MIT
from __future__ import annotations

import sys

import poly
from hir import hir
from ocaml_rt import Cons, Nil, Some
from semantic import format_parse
from syntax import ast, diag


class Asker:
    def __init__(self) -> None:
        self.asked = bytearray()

    def ask(self, s: bytes) -> None:
        self.asked.extend(s)
        self.asked.extend(b";")


def hexed(s: bytes) -> bytes:
    return s.hex().encode()


def num(n: int) -> bytes:
    return str(n).encode()


def lit(s: bytes) -> bytes:
    return b"'" + hexed(s) + b"'"


def joined(l: Cons[bytes] | Nil) -> bytes:
    out: list[bytes] = []
    while isinstance(l, Cons):
        out.append(l.head)
        l = l.tail
    return b" ".join(out)


def flag(b: bool) -> bytes:
    return b"true" if b else b"false"


def template(text: bytes) -> bytes:
    a = Asker()

    def positional(k: int) -> bytes:
        a.ask(b"arg " + num(k))
        return num(k)

    def named(n: bytes) -> bytes:
        a.ask(b"arg " + hexed(n))
        return b"x" + hexed(n)

    def lookup(x: bytes, l: poly.Key_of[bytes] | poly.Attr_of[bytes]) -> bytes:
        match l:
            case poly.Attr_of(n):
                s = b"." + hexed(n)
            case poly.Key_of(n):
                s = b"[" + hexed(n) + b"]"
        a.ask(s)
        return x + s

    def field(x: bytes, conv: int, spec: poly.Lit_of[bytes] | poly.None_ | poly.Dyn_of[Cons[bytes] | Nil]) -> bytes:
        match spec:
            case poly.None_():
                s = b""
            case poly.Lit_of(t):
                s = b":" + lit(t)
            case poly.Dyn_of(ps):
                s = b":(" + joined(ps) + b")"
        part = b"{" + x + b"!" + (b"" if conv == 0 else bytes([conv])) + s + b"}"
        a.ask(part)
        return part

    try:
        r = format_parse.str_format(ast.no_loc, text, positional, named, lit, lookup, field)
        return bytes(a.asked) + b" = " + joined(r)
    except diag.Error as e:
        return bytes(a.asked) + b" error " + e.a1


def percent(text: bytes) -> bytes:
    a = Asker()

    def conversion(c: format_parse.Conversion) -> bytes:
        key = c.key
        k = b"-" if key is None else b"k" + hexed(key.v)
        precision = c.precision
        p = b"-" if precision is None else b"p" + precision.v
        part = b"%(" + k + b")" + c.shown + b":" + c.spec + b":" + p + b":" + flag(c.star_width) + b":" + flag(c.star_precision) + b":" + c.flags + b":" + c.width
        a.ask(part)
        return part

    try:
        r = format_parse.percent(ast.no_loc, text, lit, conversion)
        return bytes(a.asked) + b" = " + joined(r)
    except diag.Error as e:
        return bytes(a.asked) + b" error " + e.a1


def spec(t: hir.Ty, text: bytes) -> bytes:
    r = format_parse.spec_error(t, text)
    return b"fine" if r is None else r.v


def fstring(text: bytes, ascii_: Some[bool] | None) -> bytes:
    r = format_parse.as_fstring(ascii_, text)
    return b"-" if r is None else num(r.v)


def answer(q: str) -> bytes:
    what, _, h = q.partition(" ")
    text = bytes.fromhex(h)
    if what == "template":
        return template(text)
    if what == "percent":
        return percent(text)
    if what == "fstring":
        return fstring(text, None) + b" " + fstring(text, Some(False))
    return spec(hir.TStr_, text) + b" | " + spec(hir.TFloat_, text) + b" | " + spec(hir.TInt_, text)


def main() -> None:
    sys.setrecursionlimit(100_000)
    with open(sys.argv[1]) as f:
        questions = f.read().splitlines()
    out = bytearray()
    for _ in range(int(sys.argv[3])):
        out = bytearray()
        for q in questions:
            out.extend(answer(q))
            out.extend(b"\n")
    with open(sys.argv[2], "wb") as g:
        g.write(bytes(out))


main()
