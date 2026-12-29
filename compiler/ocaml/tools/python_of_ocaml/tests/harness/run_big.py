# SPDX-License-Identifier: MIT
from __future__ import annotations

import sys

from ocaml_rt import read_file, string_of_bool, string_of_int
from syntax import bigint as b


def show(q: bytes) -> bytes:
    op, one, two = q.split(b" ")
    x = b.of_string(one)
    y = b.of_string(two)
    v = b.to_int(y)
    k = 0 if v is None else v.v
    s = b.to_string
    try:
        match op.decode():
            case "add":
                return s(b.add(x, y))
            case "sub":
                return s(b.sub(x, y))
            case "mul":
                return s(b.mul(x, y))
            case "div":
                return s(b.fdiv(x, y))
            case "mod":
                return s(b.fmod(x, y))
            case "tdiv":
                d, r = b.tdivmod(x, y)
                return s(d) + b" " + s(r)
            case "cmp":
                return string_of_int(b.compare(x, y)) + string_of_bool(b.equal(x, y))
            case "shl":
                return s(b.shift_left(x, k & 255))
            case "shr":
                return s(b.shift_right(x, k & 255))
            case "pow":
                return s(b.pow(x, k & 15))
            case "not":
                return s(b.lognot(x))
            case "wrap":
                w = b.to_int64(x)
                return string_of_int(b.to_int64_wrapped(x)) + (b"-" if w is None else string_of_int(w.v))
            case "bits":
                return string_of_int(b.bit_length(x))
            case "float":
                return f"{b.to_float(x):.17e}".encode()
            case "hex":
                return b.to_string_base(16, x) + b.to_string_base(2, x)
            case _:
                return s(b.of_int(k))
    except ZeroDivisionError:
        return b"zero"


def main() -> None:
    questions = [q for q in read_file(sys.argv[1].encode()).split(b"\n") if q != b""]
    out = bytearray()
    for i in range(int(sys.argv[3])):
        for q in questions:
            r = show(q)
            if i == 0:
                out.extend(r)
                out.extend(b"\n")
    with open(sys.argv[2], "wb") as f:
        f.write(bytes(out))


main()
