# SPDX-License-Identifier: MIT
"""Reads the register VM's image as far as its functions (compiler/ocaml/src/vm/vmgen.ml, write_image) to
say where two images first differ: a table and an index, or a function, an instruction and its line."""
from __future__ import annotations

import re
import struct
from collections.abc import Iterator
from itertools import zip_longest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def opcodes() -> list[str]:
    """The instructions' names in order, of runtime/vm/opcodes.def."""
    text = re.sub(r"/\*.*?\*/", "", (ROOT / "runtime" / "vm" / "opcodes.def").read_text(encoding="utf-8"), flags=re.S)
    return re.findall(r"\bOP\((\w+)\)", text)


class Reader:
    def __init__(self, data: bytes) -> None:
        self.data = data
        self.at = 0

    def raw(self, n: int) -> bytes:
        self.at += n
        return self.data[self.at - n:self.at]

    def u8(self) -> int:
        return self.raw(1)[0]

    def u16(self) -> int:
        return int(struct.unpack("<H", self.raw(2))[0])

    def u32(self) -> int:
        return int(struct.unpack("<I", self.raw(4))[0])

    def text(self) -> str:
        return self.raw(self.u32()).decode("utf-8", "surrogateescape")

    def ztext(self) -> str:
        s = self.text()
        self.raw(1)
        return s


def descriptor(r: Reader) -> list[int]:
    kind = r.u8()
    match kind:
        case 5:
            return [kind, r.u32(), r.u8()]
        case 6 | 16:
            return [kind, r.u32(), r.u32()]
        case 7 | 8 | 14:
            return [kind, r.u32()]
        case 9 | 18 | 21:
            return [kind, *(r.u32() for _ in range(r.u32()))]
        case 15:
            head = [r.u32(), r.u32()]
            return [kind, *head, *(r.u32() for _ in range(2 * r.u32())), r.u32(), r.u32(), r.u32()]
        case 22:
            return [kind, r.u32(), *(r.u32() for _ in range(r.u32()))]
        case 19 | 20:
            return [kind, r.u8()]
        case _:
            return [kind]


def parameter(r: Reader) -> tuple[str, int, int, object]:
    name, kind, default = r.text(), r.u8(), r.u8()
    return name, kind, default, r.raw(8) if default in (4, 5, 9) else r.text() if default == 6 else None


def parts(data: bytes) -> Iterator[tuple[str, object]]:
    """An image's parts in order, each with where it is."""
    r = Reader(data)
    names = opcodes()
    yield "the header", r.raw(8)
    for i in range(r.u32()):
        kind = r.u8()
        yield f"constant {i}", (kind, r.text() if kind in (2, 3) else r.raw(8))
    for i in range(r.u32()):
        yield f"type {i}", descriptor(r)
    for _ in range(r.u32()):
        link = r.ztext()
        shown, qual, file, line = r.ztext(), r.ztext(), r.ztext(), r.u32()
        nparams, nregs = r.u16(), r.u16()
        types = [r.u32() for _ in range(nparams + 3)]
        params = [parameter(r) for _ in range(nparams)]
        head = (link, shown, qual, file, line, nparams, types, params)
        size = r.u32()
        r.raw(-r.at % 4)
        code = [r.u32() for _ in range(size)]
        lines = [(r.u32(), r.u32()) for _ in range(r.u32())]
        yield f"function {link}", head
        for pc, w in enumerate(code):
            at = next((n for start, n in reversed(lines) if start <= pc), 0)
            op = names[w & 255] if w & 255 < len(names) else "?"
            yield f"function {link}, line {at}, word {pc}", f"{w:#010x} ({op} {w >> 8 & 255} {w >> 16 & 255} {w >> 24})"
        yield f"function {link}: registers", nregs
        yield f"function {link}: lines", lines
        yield f"function {link}: handlers", [(r.u32(), r.u32(), r.u32(), r.u32(), r.u16(), r.u16()) for _ in range(r.u32())]
        yield f"function {link}: typed registers", [(r.u16(), r.u16(), r.u32()) for _ in range(r.u32())]
    yield "after the functions (classes, names, globals, lines of source)", data[r.at:]


def difference(want: bytes, got: bytes) -> str:
    """Where two images first differ; empty: nowhere."""
    if want == got:
        return ""
    try:
        for a, b in zip_longest(parts(want), parts(got), fillvalue=("the end", None)):
            if a != b:
                if isinstance(a[1], bytes) and isinstance(b[1], bytes):
                    k = next((i for i, (x, y) in enumerate(zip(a[1], b[1])) if x != y), min(len(a[1]), len(b[1])))
                    a, b = (a[0], a[1][max(0, k - 30):k + 30]), (b[0], b[1][max(0, k - 30):k + 30])
                return f"{a[0]}: want {a[1]!r}\n  got  {b[0]}: {b[1]!r}"
    except (struct.error, IndexError) as e:
        return f"the image cannot be read: {e}"
    return "the images differ where the reader does not look"
