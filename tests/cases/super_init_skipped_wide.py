"""More than 64, and more than 128, fields that may be read before they are set (item 6,
the decision 4): their set bits are an array of 64-bit words,
bit i in word i // 64. Wide.__init__ is skipped by Lazy's, so all its 130 fields may be unset;
Late has 70 fields assigned after a super().__init__() that lets self be seen. Reads, writes,
hasattr(), getattr() with a default, a computed setattr(), a Protocol read and a class pattern on
fields in the first, second and third words; then a read of an unset one, CPython's
AttributeError."""

from typing import Protocol


class HasF100(Protocol):
    f100: int


class Wide:
    def __init__(self, k: int) -> None:
        self.f000 = k + 0
        self.f001 = k + 1
        self.f002 = k + 2
        self.f003 = k + 3
        self.f004 = k + 4
        self.f005 = k + 5
        self.f006 = k + 6
        self.f007 = k + 7
        self.f008 = k + 8
        self.f009 = k + 9
        self.f010 = k + 10
        self.f011 = k + 11
        self.f012 = k + 12
        self.f013 = k + 13
        self.f014 = k + 14
        self.f015 = k + 15
        self.f016 = k + 16
        self.f017 = k + 17
        self.f018 = k + 18
        self.f019 = k + 19
        self.f020 = k + 20
        self.f021 = k + 21
        self.f022 = k + 22
        self.f023 = k + 23
        self.f024 = k + 24
        self.f025 = k + 25
        self.f026 = k + 26
        self.f027 = k + 27
        self.f028 = k + 28
        self.f029 = k + 29
        self.f030 = k + 30
        self.f031 = k + 31
        self.f032 = k + 32
        self.f033 = k + 33
        self.f034 = k + 34
        self.f035 = k + 35
        self.f036 = k + 36
        self.f037 = k + 37
        self.f038 = k + 38
        self.f039 = k + 39
        self.f040 = k + 40
        self.f041 = k + 41
        self.f042 = k + 42
        self.f043 = k + 43
        self.f044 = k + 44
        self.f045 = k + 45
        self.f046 = k + 46
        self.f047 = k + 47
        self.f048 = k + 48
        self.f049 = k + 49
        self.f050 = k + 50
        self.f051 = k + 51
        self.f052 = k + 52
        self.f053 = k + 53
        self.f054 = k + 54
        self.f055 = k + 55
        self.f056 = k + 56
        self.f057 = k + 57
        self.f058 = k + 58
        self.f059 = k + 59
        self.f060 = k + 60
        self.f061 = k + 61
        self.f062 = k + 62
        self.f063 = k + 63
        self.f064 = k + 64
        self.f065 = k + 65
        self.f066 = k + 66
        self.f067 = k + 67
        self.f068 = k + 68
        self.f069 = k + 69
        self.f070 = k + 70
        self.f071 = k + 71
        self.f072 = k + 72
        self.f073 = k + 73
        self.f074 = k + 74
        self.f075 = k + 75
        self.f076 = k + 76
        self.f077 = k + 77
        self.f078 = k + 78
        self.f079 = k + 79
        self.f080 = k + 80
        self.f081 = k + 81
        self.f082 = k + 82
        self.f083 = k + 83
        self.f084 = k + 84
        self.f085 = k + 85
        self.f086 = k + 86
        self.f087 = k + 87
        self.f088 = k + 88
        self.f089 = k + 89
        self.f090 = k + 90
        self.f091 = k + 91
        self.f092 = k + 92
        self.f093 = k + 93
        self.f094 = k + 94
        self.f095 = k + 95
        self.f096 = k + 96
        self.f097 = k + 97
        self.f098 = k + 98
        self.f099 = k + 99
        self.f100 = k + 100
        self.f101 = k + 101
        self.f102 = k + 102
        self.f103 = k + 103
        self.f104 = k + 104
        self.f105 = k + 105
        self.f106 = k + 106
        self.f107 = k + 107
        self.f108 = k + 108
        self.f109 = k + 109
        self.f110 = k + 110
        self.f111 = k + 111
        self.f112 = k + 112
        self.f113 = k + 113
        self.f114 = k + 114
        self.f115 = k + 115
        self.f116 = k + 116
        self.f117 = k + 117
        self.f118 = k + 118
        self.f119 = k + 119
        self.f120 = k + 120
        self.f121 = k + 121
        self.f122 = k + 122
        self.f123 = k + 123
        self.f124 = k + 124
        self.f125 = k + 125
        self.f126 = k + 126
        self.f127 = k + 127
        self.f128 = k + 128
        self.f129 = k + 129


class Lazy(Wide):
    def __init__(self, ready: bool) -> None:
        self.ready = ready
        if ready:
            super().__init__(1000)


class Base:
    def __init__(self) -> None:
        self.ok = True
        self.hook()

    def hook(self) -> None:
        pass


class Late(Base):
    def __init__(self) -> None:
        super().__init__()
        self.g00 = 0
        self.g01 = 1
        self.g02 = 2
        self.g03 = 3
        self.g04 = 4
        self.g05 = 5
        self.g06 = 6
        self.g07 = 7
        self.g08 = 8
        self.g09 = 9
        self.g10 = 10
        self.g11 = 11
        self.g12 = 12
        self.g13 = 13
        self.g14 = 14
        self.g15 = 15
        self.g16 = 16
        self.g17 = 17
        self.g18 = 18
        self.g19 = 19
        self.g20 = 20
        self.g21 = 21
        self.g22 = 22
        self.g23 = 23
        self.g24 = 24
        self.g25 = 25
        self.g26 = 26
        self.g27 = 27
        self.g28 = 28
        self.g29 = 29
        self.g30 = 30
        self.g31 = 31
        self.g32 = 32
        self.g33 = 33
        self.g34 = 34
        self.g35 = 35
        self.g36 = 36
        self.g37 = 37
        self.g38 = 38
        self.g39 = 39
        self.g40 = 40
        self.g41 = 41
        self.g42 = 42
        self.g43 = 43
        self.g44 = 44
        self.g45 = 45
        self.g46 = 46
        self.g47 = 47
        self.g48 = 48
        self.g49 = 49
        self.g50 = 50
        self.g51 = 51
        self.g52 = 52
        self.g53 = 53
        self.g54 = 54
        self.g55 = 55
        self.g56 = 56
        self.g57 = 57
        self.g58 = 58
        self.g59 = 59
        self.g60 = 60
        self.g61 = 61
        self.g62 = 62
        self.g63 = 63
        self.g64 = 64
        self.g65 = 65
        self.g66 = 66
        self.g67 = 67
        self.g68 = 68
        self.g69 = 69

    def hook(self) -> None:
        print("hook", hasattr(self, "g00"), hasattr(self, "g69"))


def f100_of(x: HasF100) -> int:
    return x.f100


def describe(w: Wide) -> str:
    match w:
        case Wide(f129=0):
            return "zero"
        case Wide(f129=n):
            return f"f129={n}"
        case _:
            return "no f129"


def main() -> None:
    a = Lazy(True)
    b = Lazy(False)
    print(a.f000, a.f063, a.f064, a.f127, a.f128, a.f129)
    print(hasattr(b, "f000"), hasattr(b, "f064"), hasattr(b, "f128"), getattr(b, "f129", -1))
    b.f064 = 7
    setattr(b, ["f128"][0], 8)
    print(
        hasattr(b, "f063"),
        hasattr(b, "f064"),
        hasattr(b, "f065"),
        hasattr(b, ["f128"][0]),
        b.f064,
        b.f128,
    )
    print(f100_of(a), describe(a), describe(b), describe(Wide(0)))
    b.f129 = 0
    print(describe(b))
    c = Late()
    print(c.g00, c.g63, c.g64, c.g69, hasattr(c, ["g69"][0]))
    print(hasattr(b, ["f100"][0]), getattr(b, "f100", -1))
    print(f100_of(b))


if __name__ == "__main__":
    main()
