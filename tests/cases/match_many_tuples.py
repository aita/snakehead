# SPDX-License-Identifier: MIT
# A match of many cases that take a tuple of objects apart: what it takes to check it grows with the cases, and not twofold
# with each.
from dataclasses import dataclass


@dataclass
class Num:
    n: int


@dataclass
class Text:
    s: str


def which(a: Num | Text, b: Num | Text) -> str:
    match (a, b):
        case (Num(x), Num(y)) if x == 0 and y == 0:
            return "0"
        case (Num(x), Text(s)) if x == 1:
            return s + "1"
        case (Num(x), Num(y)) if x == 2 and y == 4:
            return "2"
        case (Num(x), Text(s)) if x == 3:
            return s + "3"
        case (Num(x), Num(y)) if x == 4 and y == 16:
            return "4"
        case (Num(x), Text(s)) if x == 5:
            return s + "5"
        case (Num(x), Num(y)) if x == 6 and y == 36:
            return "6"
        case (Num(x), Text(s)) if x == 7:
            return s + "7"
        case (Num(x), Num(y)) if x == 8 and y == 64:
            return "8"
        case (Num(x), Text(s)) if x == 9:
            return s + "9"
        case (Num(x), Num(y)) if x == 10 and y == 100:
            return "10"
        case (Num(x), Text(s)) if x == 11:
            return s + "11"
        case (Num(x), Num(y)) if x == 12 and y == 144:
            return "12"
        case (Num(x), Text(s)) if x == 13:
            return s + "13"
        case (Num(x), Num(y)) if x == 14 and y == 196:
            return "14"
        case (Num(x), Text(s)) if x == 15:
            return s + "15"
        case (Num(x), Num(y)) if x == 16 and y == 256:
            return "16"
        case (Num(x), Text(s)) if x == 17:
            return s + "17"
        case (Num(x), Num(y)) if x == 18 and y == 324:
            return "18"
        case (Num(x), Text(s)) if x == 19:
            return s + "19"
        case (Num(x), Num(y)) if x == 20 and y == 400:
            return "20"
        case (Num(x), Text(s)) if x == 21:
            return s + "21"
        case (Num(x), Num(y)) if x == 22 and y == 484:
            return "22"
        case (Num(x), Text(s)) if x == 23:
            return s + "23"
        case (Num(x), Num(y)) if x == 24 and y == 576:
            return "24"
        case (Num(x), Text(s)) if x == 25:
            return s + "25"
        case (Num(x), Num(y)) if x == 26 and y == 676:
            return "26"
        case (Num(x), Text(s)) if x == 27:
            return s + "27"
        case (Num(x), Num(y)) if x == 28 and y == 784:
            return "28"
        case (Num(x), Text(s)) if x == 29:
            return s + "29"
        case (Text(s), Text(t)):
            return s + t
        case _:
            return "none"


for k in range(-1, 31):
    print(which(Num(k), Num(k * k)), which(Num(k), Text("t")), which(Text("a"), Text(str(k))), which(Text("a"), Num(k)))
