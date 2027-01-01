# snakehead: mode=python
# SPDX-License-Identifier: MIT
"""The members of Enums as values: by name, by value, in order, aliases among them, few and more than 32."""

import json
from enum import Enum, IntEnum


class Color(Enum):
    RED = 1
    GREEN = 2
    CRIMSON = 1
    PAIR = (1, 2)


class Big(IntEnum):
    A0 = 0; A1 = 1; A2 = 2; A3 = 3; A4 = 4; A5 = 5; A6 = 6; A7 = 7; A8 = 8; A9 = 9
    B0 = 10; B1 = 11; B2 = 12; B3 = 13; B4 = 14; B5 = 15; B6 = 16; B7 = 17; B8 = 18; B9 = 19
    C0 = 20; C1 = 21; C2 = 22; C3 = 23; C4 = 24; C5 = 25; C6 = 26; C7 = 27; C8 = 28; C9 = 29
    D0 = 30; D1 = 31; D2 = 32; D3 = 33; TWICE = 3


print(json.loads("1"), list(Color), len(Color), Color["CRIMSON"], Color["RED"] is Color(1), Color((1, 2)))
print(len(Big), list(Big)[-1], Big["TWICE"], Big(33))
for c, k in ((Color, "BLUE"), (Color, 1), (Big, "Z")):
    try:
        print(c[k])
    except (KeyError, TypeError) as e:
        print(type(e).__name__, e)
for c in Color:
    print(c.name, c.value, c in Color, c == Color[c.name])
a, b, c = Color
print(a, b, c, sorted(Big)[:2])
