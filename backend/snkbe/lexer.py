# SPDX-License-Identifier: MIT
"""The words of MIR's text form, which looks like Rust's (docs/design/mir-syntax.md)."""

from __future__ import annotations

from dataclasses import dataclass
from enum import Enum

from snkbe.layout import MirError


class Tok(Enum):
    WORD = "a name"  # `x`, `sat::add`; `r#match`, which is no word of the syntax
    LABEL = "a label"  # 'head
    NUMBER = "a number"  # its text, with its type if it says one: `0i32`
    STRING = "a string"
    LINE = "a line"  # @12
    PUNCT = "punctuation"
    END = "the end"


@dataclass
class Token:
    kind: Tok
    text: str
    line: int
    data: bytes = b""  # a string's
    raw: bool = False  # `r#name`
    at: int = 0  # where it begins and ends in the text
    end: int = 0


# longer ones first
PUNCT = ["#![", "::<", "->", "=>", "#[", "(", ")", "{", "}", "[", "]", "<", ">", ",", ":", ";", "=", ".", "&", "_"]
NOT_FINITE = ["inf", "nan", "inff32", "nanf32", "inff64", "nanf64"]
HEX = "0123456789abcdefABCDEF"
# words that are no value's name, unless written `r#name`
RESERVED = [
    "_", "as", "become", "br", "call", "call_ptr", "const", "else", "extern", "fn", "if", "inf", "match", "module",
    "nan", "null", "op", "pub", "return", "static", "struct", "trap", "type", "unreachable", "use", "zero",
]  # fmt: skip


NAME = "_abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"


def is_name_char(c: str) -> bool:
    """(The loops of `lex` ask NAME themselves: a call for each character is half their time.)"""
    return c != "" and c in NAME


def plain_name(name: str) -> bool:
    """A name that can be written as it is (or with `r#`)."""
    return name != "" and not name[0].isdigit() and all(is_name_char(c) for c in name)


def show_name(name: str) -> str:
    return f"r#{name}" if name in RESERVED else name


def lex(text: str) -> list[Token]:
    out: list[Token] = []
    i = 0
    line = 1
    before = 0
    n = len(text)
    while i < n:
        c = text[i]
        start = i
        if c == "\n":
            line += 1
            i += 1
        elif c == " " or c == "\t" or c == "\r":
            i += 1
        elif c == "/" and text.startswith("//", i):
            while i < n and text[i] != "\n":
                i += 1
        elif c == '"':
            i += 1
            data = bytearray()
            while i < n and text[i] != '"' and text[i] != "\n":
                if text[i] == "\\":
                    pair = text[i + 2 : i + 4]
                    if text[i + 1 : i + 2] != "x" or len(pair) != 2 or pair[0] not in HEX or pair[1] not in HEX:
                        raise MirError(f"line {line}: an escape is \\x and two hex digits")
                    data.append(int(pair, 16))
                    i += 4
                else:
                    data.extend(text[i].encode("utf-8"))
                    i += 1
            if i >= n or text[i] != '"':
                raise MirError(f"line {line}: a string without its end")
            i += 1
            out.append(Token(Tok.STRING, "a string", line, bytes(data)))
        elif c == "'" or c == "@":
            i += 1
            while i < n and text[i] in NAME:
                i += 1
            if i == start + 1:
                raise MirError(f"line {line}: '{c}' without a name")
            word = text[start + 1 : i]
            if c == "@" and not word.isdigit():
                raise MirError(f"line {line}: a source line is a number, not '{word}'")
            out.append(Token(Tok.LABEL if c == "'" else Tok.LINE, word, line))
        elif c.isdigit() or (c == "-" and not text.startswith("->", i)):
            i += 1
            while i < n and (
                text[i] in NAME
                or (text[i] == "." and text[i + 1 : i + 2].isdigit())
                or (text[i] in "+-" and text[i - 1] in "eE" and not text.startswith("0x", start))
            ):
                i += 1
            out.append(Token(Tok.NUMBER, text[start:i], line))
        elif is_name_char(c):
            raw = c == "r" and text.startswith("r#", i)
            i += 2 if raw else 0
            first = i
            while i < n and text[i] in NAME:
                i += 1
            while i < n and text[i] == ":" and text.startswith("::", i) and is_name_char(text[i + 2 : i + 3]):
                i += 2
                while i < n and text[i] in NAME:
                    i += 1
            word = text[first:i]
            if word == "":
                raise MirError(f"line {line}: 'r#' without a name")
            if word == "_":
                out.append(Token(Tok.PUNCT, "_", line))
            elif not raw and word in NOT_FINITE:
                out.append(Token(Tok.NUMBER, word, line))
            else:
                out.append(Token(Tok.WORD, word, line, b"", raw))
        else:
            for p in PUNCT:
                if text.startswith(p, i):
                    out.append(Token(Tok.PUNCT, p, line))
                    i += len(p)
                    break
            if i == start:
                raise MirError(f"line {line}: '{c}' begins nothing")
        if len(out) > before:
            before = len(out)
            out[-1].at = start
            out[-1].end = i
    out.append(Token(Tok.END, "the end", line))
    return out


def quote(data: bytes) -> str:
    out: list[str] = []
    for b in data:
        plain = 32 <= b < 127 and b != 34 and b != 92
        out.append(chr(b) if plain else f"\\x{b:02x}")
    return '"' + "".join(out) + '"'
