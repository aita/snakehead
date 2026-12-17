# SPDX-License-Identifier: MIT
"""gdb's view of snakehead::Int (docs/design/integers.md section 1): the value, of any size.

    (gdb) source runtime/debug/snakehead_gdb.py

A small int is held as twice its value, False and True as 3 and 7, a big one as the address of its
bigint::Big plus one: the sign and the digit count in Big::size, then 30-bit digits, least
significant first. Checked by tests/debug_test.py."""
import gdb  # type: ignore[import-not-found]

SHIFT = 30


def int_value(word: int, read_big) -> object:
    """The Python value of a word (an int, or a bool); read_big(address) gives (size, digits)."""
    if word & 1 == 0:
        return word >> 1
    if word == 3:
        return False
    if word == 7:
        return True
    size, digits = read_big(word - 1)
    value = 0
    for d in reversed(digits):
        value = (value << SHIFT) | d
    return -value if size < 0 else value


def _read_big(address: int) -> tuple[int, list[int]]:
    big = gdb.Value(address).cast(gdb.lookup_type("snakehead::bigint::Big").pointer())
    size = int(big["size"])
    digits_at = (big + 1).cast(gdb.lookup_type("unsigned int").pointer())
    return size, [int(digits_at[i]) for i in range(abs(size))]


class IntPrinter:
    def __init__(self, val: gdb.Value) -> None:
        self.val = val

    def to_string(self) -> str:
        word = int(self.val["w_"])
        return str(int_value(word, _read_big))


def lookup(val: gdb.Value):
    t = val.type.strip_typedefs()
    if t.code == gdb.TYPE_CODE_STRUCT and t.tag == "snakehead::Int" and any(f.name == "w_" for f in t.fields()):
        return IntPrinter(val)
    return None


gdb.pretty_printers.append(lookup)
