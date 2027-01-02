# SPDX-License-Identifier: MIT
"""A register VM's image read into its parts (docs/design/microcontroller.md, 3.3), for the tests: a
listing of its code, and where each part stands in the file, which the fuzz test damages.

    python tests/image_listing.py IMAGE.shbc [FUNCTION...]     # the listing, of the functions whose name holds one of these
"""
from __future__ import annotations

import re
import struct
import sys
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OPS = re.findall(r"OP\((\w+)\)", re.sub(r"/\*.*?\*/", "", (ROOT / "runtime" / "vm" / "opcodes.def").read_text(encoding="utf-8"), flags=re.S))
TWO_WORDS = {"UNBOX"}
ONE_WORD = {"EQT", "ORD", "LFIND", "CMPIF", "CALL", "CALLV", "CALLM", "CALLN", "NOTNONE", "FUNC", "BIND", "BINDV", "RESUME", "NEWLIST", "LIN",
            "DITEMS", "NEWTUP", "TOSTR", "REPR", "TRUTH", "NEWEXC", "ISINST", "ECHO", "BOX", "ANYIS", "DYN", "DYN2", "QDYN", "DYNTO",
            "JFEQI", "JFNEI", "JFLTI", "JFLEI", "JFGTI", "JFGEI", "JFEQF", "JFNEF", "JFLTF", "JFLEF", "JFGTF", "JFGEF", "FORLT", "FORGT",
            "LGETV", "LSETV", "LAPPENDV", "FIX"}
TAGS = {0: "int", 1: "float", 2: "bool", 3: "None", 4: "str", 5: "list", 6: "dict", 7: "class", 8: "opt", 9: "tuple", 10: "exc", 11: "gen", 12: "func",
        13: "Any", 14: "tupleof", 15: "enum", 16: "view", 17: "type", 18: "anyof", 19: "kind", 20: "bytes", 21: "union", 22: "protocol", 23: "steps", 24: "shared", 25: "function"}


@dataclass
class Func:
    name: str
    nparams: int
    nregs: int
    ptypes: list[int]
    rtype: int
    ytype: int
    gtype: int
    code: list[int]
    code_at: int      # the offset of its code in the file
    handlers: list[tuple[int, int, int, int, int]]
    rtypes: list[tuple[int, int]]
    params: list[tuple[str, int, int]]


@dataclass
class Image:
    consts: list[object] = field(default_factory=list)
    types: list[tuple[object, ...]] = field(default_factory=list)
    funcs: list[Func] = field(default_factory=list)
    classes: list[tuple[str, str, list[tuple[str, int]], int, list[str]]] = field(default_factory=list)
    funcrefs: list[str] = field(default_factory=list)
    classrefs: list[str] = field(default_factory=list)
    globals: list[tuple[str, int]] = field(default_factory=list)
    natives: list[str] = field(default_factory=list)
    entry: str = ""
    modes: dict[str, str] = field(default_factory=dict)  # by the module: what it is written in
    # (name, start, end) of each part of the file
    parts: list[tuple[str, int, int]] = field(default_factory=list)


class Reader:
    def __init__(self, data: bytes) -> None:
        self.data = data
        self.at = 0

    def take(self, form: str) -> int:
        (v,) = struct.unpack_from("<" + form, self.data, self.at)
        self.at += struct.calcsize("<" + form)
        return int(v)

    def u8(self) -> int:
        return self.take("B")

    def u16(self) -> int:
        return self.take("H")

    def u32(self) -> int:
        return self.take("I")

    def raw(self, n: int) -> bytes:
        self.at += n
        return self.data[self.at - n:self.at]

    def text(self) -> str:
        return self.raw(self.u32()).decode("utf-8", "surrogatepass")

    def ztext(self) -> str:
        s = self.text()
        self.at += 1
        return s


def read_type(r: Reader) -> tuple[object, ...]:
    tag = r.u8()
    name = TAGS[tag]
    match name:
        case "list":
            return (name, r.u32(), r.u8())
        case "dict" | "view" | "shared":
            return (name, r.u32(), r.u32())
        case "class" | "opt" | "tupleof" | "steps":
            return (name, r.u32())
        case "function":
            return (name, r.u32(), [r.u32() for _ in range(r.u32())])
        case "tuple" | "anyof" | "union":
            return (name, [r.u32() for _ in range(r.u32())])
        case "protocol":
            n = r.u32()
            return (name, n, [r.u32() for _ in range(r.u32())])
        case "kind" | "bytes":
            return (name, r.u8())
        case "enum":
            a, b = r.u32(), r.u32()
            return (name, a, b, [(r.u32(), r.u32()) for _ in range(r.u32())], r.u32(), r.u32(), r.u32())
    return (name,)


def read_func(r: Reader) -> Func:
    name = r.ztext()
    for _ in range(3):
        r.ztext()
    r.u32()
    nparams, nregs = r.u16(), r.u16()
    ptypes = [r.u32() for _ in range(nparams)]
    rtype, ytype, gtype = r.u32(), r.u32(), r.u32()
    params = []
    for _ in range(nparams):
        pname, kind, dflt = r.text(), r.u8(), r.u8()
        if dflt in (4, 5, 9):
            r.take("Q")
        elif dflt == 6:
            r.text()
        params.append((pname, kind, dflt))
    ncode = r.u32()
    r.at = (r.at + 3) & ~3
    code_at = r.at
    code = [r.u32() for _ in range(ncode)]
    for _ in range(r.u32()):
        r.take("Q")
    handlers = []
    for _ in range(r.u32()):
        start, end, target, cls = r.u32(), r.u32(), r.u32(), r.take("i")
        handlers.append((start, end, target, cls, r.u16()))
        r.u16()
    rtypes = []
    for _ in range(r.u32()):
        reg = r.u16()
        r.u16()
        rtypes.append((reg, r.u32() - 1))
    return Func(name, nparams, nregs, ptypes, rtype, ytype, gtype, code, code_at, handlers, rtypes, params)


def read_tag(r: Reader) -> None:
    raise ValueError("a class with reflection's facts is not read here")


def read_class(r: Reader) -> tuple[str, str, list[tuple[str, int]], int, list[str]]:
    link = r.text()
    for _ in range(3):
        r.text()
    base = r.text()
    fields = [(r.ztext(), r.u32()) for _ in range(r.u32())]
    flags = r.u8()
    for which in (1, 2):
        if flags & which:
            for _ in range(r.u32() & 0xFFFFFFF):
                r.u32()
    if flags & 16:
        for _ in range(r.u32()):
            r.u32()
    if flags & 128:
        for _ in range(r.u32()):
            r.raw(8)
        r.u8()
        for _ in range(r.u32()):
            r.u32()
            r.u8()
            for _ in range(r.u32()):
                read_tag(r)
            for _ in range(r.u32()):
                read_tag(r)
    for _ in range(r.u32()):
        r.text()
        if r.u8() in (2, 3):
            r.take("Q")
    for _ in range(r.u32()):
        r.raw(12)   # (a field, its default and, where that is a constant as an Any, its type)
    vtable = [r.text() for _ in range(r.u32())]
    r.text()
    r.text()
    return (link, base, fields, flags, vtable)


def read_image(data: bytes) -> Image:
    r = Reader(data)
    im = Image()

    def part(name: str, start: int) -> None:
        im.parts.append((name, start, r.at))

    r.raw(8)
    part("header", 0)
    at = r.at
    for _ in range(r.u32()):
        tag = r.u8()
        if tag == 0:
            im.consts.append(r.take("q"))
        elif tag == 1:
            im.consts.append(struct.unpack("<d", r.raw(8))[0])
        elif tag == 2:
            im.consts.append(r.text())
        else:
            im.consts.append(r.raw(r.u32()))
    part("constants", at)
    at = r.at
    im.types = [read_type(r) for _ in range(r.u32())]
    part("types", at)
    for _ in range(r.u32()):
        at = r.at
        f = read_func(r)
        im.funcs.append(f)
        part(f"function {f.name}", at)
        part(f"code of {f.name}", f.code_at)
        im.parts[-1] = (im.parts[-1][0], f.code_at, f.code_at + 4 * len(f.code))
    for _ in range(r.u32()):
        at = r.at
        im.classes.append(read_class(r))
        part(f"class {im.classes[-1][0]}", at)
    at = r.at
    im.funcrefs = [r.text() for _ in range(r.u32())]
    im.classrefs = [r.text() for _ in range(r.u32())]
    im.globals = [(r.text(), r.u32()) for _ in range(r.u32())]
    im.natives = [r.text() for _ in range(r.u32())]
    im.entry = r.text()
    part("references", at)
    at = r.at
    for _ in range(r.u32()):
        r.text()
        r.u32()
        r.text()
    part("source", at)
    at = r.at
    im.modes = {r.text(): r.text() for _ in range(r.u32())}
    part("modes", at)
    return im


def type_name(im: Image, i: int, depth: int = 0) -> str:
    if i >= len(im.types):
        return "?" if i != 0xFFFFFFFF else "-"
    t = im.types[i]
    if depth > 4:
        return "..."
    match t[0]:
        case "list" | "opt" | "tupleof":
            return f"{t[0]}[{type_name(im, int(t[1]), depth + 1)}]"  # type: ignore[call-overload]
        case "class":
            return im.classrefs[int(t[1])]  # type: ignore[call-overload]
        case "tuple" | "union" | "anyof":
            return f"{t[0]}[{', '.join(type_name(im, j, depth + 1) for j in t[1])}]"  # type: ignore[attr-defined]
        case "dict":
            return f"dict[{type_name(im, int(t[1]), depth + 1)}, {type_name(im, int(t[2]), depth + 1)}]"  # type: ignore[call-overload]
    return str(t[0]) if len(t) == 1 else f"{t[0]}{t[1:]}"


def dyn_names() -> list[str]:
    text = (ROOT / "runtime" / "vm" / "verify.hpp").read_text(encoding="utf-8")
    return re.findall(r"X\((\w+)\)", text[text.index("#define SNAKEHEAD_DYN_OPS"):text.index("enum class CheckedOp")])


def listing(im: Image, f: Func) -> list[str]:
    dyn = dyn_names()

    def t1(i: int) -> str:
        return "-" if i == 0 else type_name(im, i - 1)

    out = [f"{f.name}({', '.join(t1(p) for p in f.ptypes)}) -> {t1(f.rtype)}  regs {f.nregs}" + (f" yields {t1(f.ytype)} returns {t1(f.gtype)}" if f.ytype else "")]
    if f.rtypes:
        out.append("  " + ", ".join(f"r{r}: {type_name(im, t)}" for r, t in f.rtypes))
    pc = 0
    while pc < len(f.code):
        ins = f.code[pc]
        op = OPS[ins & 255] if ins & 255 < len(OPS) else f"?{ins & 255}"
        a, b, c, bx = ins >> 8 & 255, ins >> 16 & 255, ins >> 24, ins >> 16
        n = 2 if op in TWO_WORDS else 1 if op in ONE_WORD else 0
        w = f.code[pc + 1:pc + 1 + n]
        text = f"  {pc:4} {op:8} {a} {b} {c}"
        if op == "LOADK":
            text = f"  {pc:4} {op:8} {a} K{bx}={im.consts[bx]!r}"
        elif op in ("LOADI", "JMP", "JT", "JF", "LOOP"):
            text = f"  {pc:4} {op:8} {a} {bx - 32768}" + (f" -> {pc + 1 + bx - 32768}" if op != "LOADI" else "")
        elif op in ("GETG", "SETG"):
            text = f"  {pc:4} {op:8} {a} {im.globals[bx][0]}: {type_name(im, im.globals[bx][1])}"
        elif op == "NEW":
            text += f"  {im.classrefs[bx]}"
        elif op in ("CALL", "FUNC", "BIND"):
            text += f"  {im.funcrefs[w[0]]}"
        elif op == "CALLN":
            text += f"  {im.natives[w[0]]}"
        elif op in ("DYN", "DYN2"):
            text += f"  {dyn[w[0] & 255] if w[0] & 255 < len(dyn) else w[0] & 255}" + (f" .{im.consts[(w[0] >> 8) - 1]!r}" if w[0] >> 8 else "")
        elif op in ("BOX", "EQT", "LIN", "TOSTR", "REPR", "TRUTH", "DYNTO", "ORD", "NEWTUP", "DITEMS"):
            text += f"  {type_name(im, w[0] & 0x3FFFFFFF)}"
        elif op in ("LGETV", "LSETV", "LAPPENDV"):
            text += f"  kind {w[0]}" if w[0] < 1 << 31 else f"  {type_name(im, w[0] & 0x3FFFFFFF)} of Any"
        elif op in ("ANYIS", "UNBOX"):
            text += f"  {type_name(im, w[0]) if not c & 1 else im.classrefs[w[0]]}" + (f" where {w[1]}" if n == 2 else "")
        elif op in ("NEWEXC", "ISINST"):
            text += f"  {im.classrefs[w[0]]}"
        elif op.startswith("JF") or op.startswith("FOR"):
            off = w[0] - (1 << 32) if w[0] >> 31 else w[0]
            text += f" -> {pc + 2 + off}"
        elif n:
            text += f"  {w}"
        out.append(text)
        pc += 1 + n
    for s, e, t, k, reg in f.handlers:
        out.append(f"  handler {s}..{e} -> {t} r{reg} {'any' if k == -1 else 'goes on' if k == -2 else im.classrefs[k]}")
    return out


def assembled(im: Image, text: str) -> tuple[list[int], dict[str, int]]:
    """Code written as a line an instruction, `OP A B C | WORD...` (`OP A BX` where it has one), and its labels, `name:`.
    An operand is a number, or an entry of the image's tables: K=constant, T=type, a class's by its name (A=type: of an Any, LGETV's and LSETV's), F=function, C=class, G=variable,
    N=native, `X=+` the first index past that table, `X=+3` the third after it; `>name` is a jump to a label."""
    named: dict[str, list[object]] = {"K": im.consts, "T": [im.classrefs[int(t[1])] if t[0] == "class" else t[0] for t in im.types],  # type: ignore[call-overload]
                                      "F": list(im.funcrefs), "C": list(im.classrefs),
                                      "G": [n for n, _ in im.globals], "N": list(im.natives)}
    lines, labels, pc = [], {}, 0
    for line in filter(None, (x.strip() for x in text.splitlines())):
        if line.endswith(":"):
            labels[line[:-1]] = pc
            continue
        head, _, words = line.partition("|")
        op, *operands = head.split()
        lines.append((pc, op, operands, words.split()))
        pc += 1 + len(words.split())
    code: list[int] = []
    for at, op, operands, words in lines:
        after = at + 1 + len(words)

        def value(x: str) -> int:
            if x.startswith(">"):
                return labels[x[1:]] - after
            table, eq, name = x.partition("=")
            if not eq:
                return int(x)
            if table == "A":
                return 1 << 31 | named["T"].index(name)
            return len(named[table]) + int(name[1:] or 0) if name.startswith("+") else named[table].index(name)

        v = [value(x) for x in operands]
        if op in ("LOADI", "JMP", "JT", "JF", "LOOP"):
            v[1] += 32768
        if op in ("LOADK", "LOADI", "GETG", "SETG", "NEW", "JMP", "JT", "JF", "LOOP") or op == "NOP" and len(v) == 2:
            code.append(OPS.index(op) | v[0] << 8 | v[1] << 16)
        else:
            a, b, c = (*v, 0, 0, 0)[:3]
            code.append(OPS.index(op) | a << 8 | b << 16 | c << 24)
        code += [value(x) & 0xFFFFFFFF for x in words]
    return code, labels


def with_code(data: bytes, im: Image, name: str, text: str, handlers: list[tuple[str, str, str, int, int]], rtypes: list[tuple[int, int]]) -> bytes:
    """The image with other code in the function of that name: its handlers (from, to and target as labels, a class
    or -1 for any, a register) and its registers' types (indexes of the type table) are these, its lines none."""
    f = next(f for f in im.funcs if f.name == name)
    code, labels = assembled(im, text)
    old = Reader(data)
    old.at = f.code_at + 4 * len(f.code)
    for size in (8, 20, 8):
        n = old.u32()
        old.at += size * n
    out = bytearray(data[:f.code_at])
    at = next(i for i in range(f.code_at - 4, f.code_at - 8, -1) if data[i:i + 4] == struct.pack("<I", len(f.code)) and not any(data[i + 4:f.code_at]))
    out[at:at + 4] = struct.pack("<I", len(code))
    out += struct.pack(f"<{len(code)}I", *code)
    out += struct.pack("<II", 0, len(handlers))
    for start, end, target, cls, reg in handlers:
        out += struct.pack("<IIIiHH", labels[start], labels[end], labels[target], cls, reg, 0)
    out += struct.pack("<I", len(rtypes))
    for reg, t in rtypes:
        out += struct.pack("<HHI", reg, 0, t + 1)
    return bytes(out) + data[old.at:]


def main() -> int:
    im = read_image(Path(sys.argv[1]).read_bytes())
    for f in im.funcs:
        if len(sys.argv) < 3 or any(n in f.name for n in sys.argv[2:]):
            print("\n".join(listing(im, f)))
    for link, base, fields, flags, vtable in im.classes:
        print(f"class {link}({base}) flags {flags}: " + ", ".join(f"{n}: {type_name(im, t)}" for n, t in fields) + (f"; vtable {vtable}" if vtable else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main())
