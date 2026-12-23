# SPDX-License-Identifier: MIT
"""The words of MIR's text form."""

from __future__ import annotations

from dataclasses import dataclass
from enum import Enum

from snkbe.layout import MirError


class Tok(Enum):
    WORD = "a word"  # of letters, digits, `_` and `.`: an instruction, a type, a field path
    VALUE = "a value"  # %name
    BLOCK = "a block"  # @name
    SYMBOL = "a symbol"  # $name or $"any name"
    NUMBER = "a number"  # its text; `inf`, `-inf` and `nan` too
    STRING = "a string"
    LINE = "a line"  # !12
    PUNCT = "punctuation"
    END = "the end"


@dataclass
class Token:
    kind: Tok
    text: str
    line: int
    data: bytes = b""  # a string's


SIGILS: dict[str, Tok] = {"%": Tok.VALUE, "@": Tok.BLOCK, "$": Tok.SYMBOL, "!": Tok.LINE}
PUNCT = "(){}[]<>,:=."
HEX = "0123456789abcdefABCDEF"


def is_name_char(c: str) -> bool:
    return c == "_" or (c.isascii() and c.isalnum())


def plain_name(name: str) -> bool:
    return name != "" and all(is_name_char(c) for c in name)


def lex(text: str) -> list[Token]:
    out: list[Token] = []
    i = 0
    line = 1
    n = len(text)
    while i < n:
        c = text[i]
        start = i
        if c == "\n":
            line += 1
            i += 1
        elif c == " " or c == "\t" or c == "\r":
            i += 1
        elif c == ";":
            while i < n and text[i] != "\n":
                i += 1
        elif text.startswith("->", i):
            out.append(Token(Tok.PUNCT, "->", line))
            i += 2
        elif c == '"' or text.startswith('$"', i):
            kind = Tok.STRING if c == '"' else Tok.SYMBOL
            i += 1 if c == '"' else 2
            data = bytearray()
            while i < n and text[i] != '"':
                if text[i] == "\\":
                    pair = text[i + 1 : i + 3]
                    if len(pair) != 2 or pair[0] not in HEX or pair[1] not in HEX:
                        raise MirError(f"line {line}: an escape is \\ and two hex digits")
                    data.append(int(pair, 16))
                    i += 3
                elif text[i] == "\n":
                    break
                else:
                    data.extend(text[i].encode("utf-8"))
                    i += 1
            if i >= n or text[i] != '"':
                raise MirError(f"line {line}: a string without its end")
            i += 1
            name = "" if kind == Tok.STRING else data.decode("utf-8")
            out.append(Token(kind, name, line, bytes(data)))
        elif c in SIGILS:
            i += 1
            while i < n and is_name_char(text[i]):
                i += 1
            if i == start + 1:
                raise MirError(f"line {line}: '{c}' without a name")
            out.append(Token(SIGILS[c], text[start + 1 : i], line))
        elif c.isdigit() or c == "-":
            i += 1
            while i < n and (
                is_name_char(text[i])
                or text[i] == "."
                or (text[i] in "+-" and text[i - 1] in "eE" and not text.startswith("0x", start))
            ):
                i += 1
            out.append(Token(Tok.NUMBER, text[start:i], line))
        elif is_name_char(c):
            while i < n and (is_name_char(text[i]) or text[i] == "."):
                i += 1
            word = text[start:i]
            out.append(Token(Tok.NUMBER if word in ["inf", "nan"] else Tok.WORD, word, line))
        elif c in PUNCT:
            out.append(Token(Tok.PUNCT, c, line))
            i += 1
        else:
            raise MirError(f"line {line}: '{c}' begins nothing")
    out.append(Token(Tok.END, "the end", line))
    return out


def quote(data: bytes) -> str:
    out: list[str] = []
    for b in data:
        plain = 32 <= b < 127 and b != 34 and b != 92
        out.append(chr(b) if plain else f"\\{b:02x}")
    return '"' + "".join(out) + '"'
