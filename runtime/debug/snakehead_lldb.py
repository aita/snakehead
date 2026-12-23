# SPDX-License-Identifier: MIT
"""lldb's view of snakehead::Int (docs/design/integers.md section 1): the value, of any size.

    (lldb) command script import runtime/debug/snakehead_lldb.py

A small int is held as twice its value, False and True as 3 and 7, a big one as the address of its
bigint::Big plus one: the sign and the digit count in Big::size, then 30-bit digits, least
significant first. Checked by tests/debug_test.py."""
import lldb  # type: ignore[import-not-found]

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


def int_summary(valobj, _internal_dict) -> str:
    word = valobj.GetChildMemberWithName("w_").GetValueAsSigned()
    process = valobj.GetProcess()
    target = valobj.GetTarget()

    def read_big(address: int) -> tuple[int, list[int]]:
        big_type = target.FindFirstType("snakehead::bigint::Big")
        error = lldb.SBError()
        size_offset = big_type.GetFieldAtIndex(1).GetOffsetInBytes() if big_type.GetNumberOfFields() > 1 else 12
        for i in range(big_type.GetNumberOfFields()):
            field = big_type.GetFieldAtIndex(i)
            if field.GetName() == "size":
                size_offset = field.GetOffsetInBytes()
        size = process.ReadUnsignedFromMemory(address + size_offset, 4, error)
        if size >= 2**31:
            size -= 2**32
        start = address + big_type.GetByteSize()
        digits = [process.ReadUnsignedFromMemory(start + 4 * i, 4, error) for i in range(abs(size))]
        return size, digits

    return str(int_value(word, read_big))


def __lldb_init_module(debugger, _internal_dict) -> None:
    debugger.HandleCommand('type summary add -F snakehead_lldb.int_summary "snakehead::Int"')
