# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
from enum import Enum, IntEnum
class Kind(Enum):
    A = 1
    B = "two"
    C = 2.5
    D = None
    E = (1, 2)
class Level(IntEnum):
    LOW = 1
    HIGH = 2
def val(k):
    return k.value
print([val(k) for k in Kind], [k.name for k in Kind], Kind(1), Kind("two"), Kind.A is Kind(1), Kind.A == 1, Level.LOW == 1, Level.LOW + Level.HIGH, Level.HIGH > 1, sorted([Level.HIGH, Level.LOW]), [k.value * 2 for k in Kind if k.value is not None], Kind["C"].value / 5, isinstance(Level.LOW, int), max(Level), {Kind.A: 1}[Kind.A])
try:
    Kind(99)
except ValueError as e:
    print("ValueError", e)
