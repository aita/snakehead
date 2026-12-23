# SPDX-License-Identifier: MIT
"""WebAssembly's binary encodings: numbers, sections, and the opcodes MIR's instructions use."""

from __future__ import annotations

from snkbe.ty import Kind, Type

I32, I64, F32, F64 = 0x7F, 0x7E, 0x7D, 0x7C
FUNCREF = 0x70
VOID = 0x40

BLOCK, LOOP, IF, ELSE, END = 0x02, 0x03, 0x04, 0x05, 0x0B
UNREACHABLE, BR, BR_IF, BR_TABLE, RETURN = 0x00, 0x0C, 0x0D, 0x0E, 0x0F
CALL, CALL_INDIRECT, DROP, SELECT = 0x10, 0x11, 0x1A, 0x1B
LOCAL_GET, LOCAL_SET, LOCAL_TEE = 0x20, 0x21, 0x22
GLOBAL_GET, GLOBAL_SET = 0x23, 0x24
I32_CONST, I64_CONST, F32_CONST, F64_CONST = 0x41, 0x42, 0x43, 0x44
I32_EQZ, I64_EQZ = 0x45, 0x50
I32_NE, I64_NE = 0x47, 0x52
I32_LT_S, I64_LT_S = 0x48, 0x53
WRAP, EXTEND_S, EXTEND_U = 0xA7, 0xAC, 0xAD
PREFIX = 0xFC

# integer instructions: the i32 opcode; the i64 one is further by the group's step
INT_BINARY: dict[str, int] = {
    "add": 0x6A, "sub": 0x6B, "mul": 0x6C, "sdiv": 0x6D, "udiv": 0x6E, "srem": 0x6F,
    "urem": 0x70, "and": 0x71, "or": 0x72, "xor": 0x73, "shl": 0x74, "ashr": 0x75, "lshr": 0x76,
}  # fmt: skip
INT_UNARY: dict[str, int] = {"clz": 0x67, "ctz": 0x68, "popcnt": 0x69}
INT_STEP = 0x7C - 0x6A
ICMP: dict[str, int] = {
    "eq": 0x46, "ne": 0x47, "slt": 0x48, "ult": 0x49, "sgt": 0x4A, "ugt": 0x4B, "sle": 0x4C,
    "ule": 0x4D, "sge": 0x4E, "uge": 0x4F,
}  # fmt: skip
ICMP_STEP = 0x51 - 0x46
# floats: the f32 opcode and the step to the f64 one
FCMP: dict[str, int] = {"eq": 0x5B, "ne": 0x5C, "lt": 0x5D, "gt": 0x5E, "le": 0x5F, "ge": 0x60}
FCMP_STEP = 0x61 - 0x5B
FLOAT: dict[str, int] = {
    "fabs": 0x8B, "fneg": 0x8C, "fceil": 0x8D, "ffloor": 0x8E, "ftrunc": 0x8F, "fnearest": 0x90,
    "fsqrt": 0x91, "fadd": 0x92, "fsub": 0x93, "fmul": 0x94, "fdiv": 0x95,
}  # fmt: skip
FLOAT_STEP = 0x99 - 0x8B
# accesses, by the type's kind and width: the load (sign-extending) and the store
LOADS: dict[tuple[Kind, int], int] = {
    (Kind.INT, 8): 0x2C, (Kind.INT, 16): 0x2E, (Kind.INT, 32): 0x28, (Kind.INT, 64): 0x29,
    (Kind.FLOAT, 32): 0x2A, (Kind.FLOAT, 64): 0x2B, (Kind.PTR, 0): 0x28,
}  # fmt: skip
STORES: dict[tuple[Kind, int], int] = {
    (Kind.INT, 8): 0x3A, (Kind.INT, 16): 0x3B, (Kind.INT, 32): 0x36, (Kind.INT, 64): 0x37,
    (Kind.FLOAT, 32): 0x38, (Kind.FLOAT, 64): 0x39, (Kind.PTR, 0): 0x36,
}  # fmt: skip


def value_type(t: Type) -> int:
    """An i8, an i16 and a pointer are an i32 here; a narrow integer is kept sign-extended."""
    if t.kind == Kind.FLOAT:
        return F32 if t.bits == 32 else F64
    return I64 if t.bits == 64 else I32


def put_u(out: bytearray, n: int) -> None:
    """Unsigned LEB128."""
    while n >= 0x80:
        out.append(n & 0x7F | 0x80)
        n >>= 7
    out.append(n)


def put_s(out: bytearray, n: int) -> None:
    """Signed LEB128."""
    while not -64 <= n < 64:
        out.append(n & 0x7F | 0x80)
        n >>= 7
    out.append(n & 0x7F)


def put_name(out: bytearray, name: str) -> None:
    data = name.encode("utf-8")
    put_u(out, len(data))
    out.extend(data)


def put_sized(out: bytearray, data: bytearray) -> None:
    put_u(out, len(data))
    out.extend(data)


def put_section(out: bytearray, number: int, count: int, items: bytearray) -> None:
    """A section that is a vector; left out if empty."""
    if count == 0:
        return
    body = bytearray()
    put_u(body, count)
    body.extend(items)
    out.append(number)
    put_sized(out, body)
