# SPDX-License-Identifier: MIT
"""The dynamic operations by name, copied from the OCaml (tests/selfhost_test.py compares them). The natives are in
vm_native_table.py."""

# The dynamic operations in order (Semantic.Dynamic.ops)
OPS = (
    "add sub mul matmul truediv floordiv mod pow lshift rshift and or xor eq ne lt le gt ge contains notcontains is isnot "
    "neg pos invert abs truth len str repr int float format getattr setattr callmethod call getitem setitem aslist boxlist "
    "next iter getslice setslice delitem delslice unpack builtin "
    "iadd isub imul imatmul itruediv ifloordiv imod ipow ilshift irshift iand ior ixor"
).split()
OP_CODES = {name: i for i, name in enumerate(OPS)}
# Those of two operands that DYN2 does (none that pushes a frame on its operands' window: a call)
DYN2_OPS = {name: True for name in OPS[:23] + ["getitem", "setattr"] + OPS[OPS.index("iadd") :]}
