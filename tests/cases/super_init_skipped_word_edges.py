"""Set bits at the edges of the 64-bit words (decision 4): classes whose construction may
skip their __init__ with exactly 64, 65, 128 and 129 fields (one word, two, two, three), and 65
late fields. hasattr() of the first and last fields, writes of the last ones after the object
was made, and vars() order and count."""


class W64:
    def __init__(self) -> None:
        self.a000 = 0
        self.a001 = 1
        self.a002 = 2
        self.a003 = 3
        self.a004 = 4
        self.a005 = 5
        self.a006 = 6
        self.a007 = 7
        self.a008 = 8
        self.a009 = 9
        self.a010 = 10
        self.a011 = 11
        self.a012 = 12
        self.a013 = 13
        self.a014 = 14
        self.a015 = 15
        self.a016 = 16
        self.a017 = 17
        self.a018 = 18
        self.a019 = 19
        self.a020 = 20
        self.a021 = 21
        self.a022 = 22
        self.a023 = 23
        self.a024 = 24
        self.a025 = 25
        self.a026 = 26
        self.a027 = 27
        self.a028 = 28
        self.a029 = 29
        self.a030 = 30
        self.a031 = 31
        self.a032 = 32
        self.a033 = 33
        self.a034 = 34
        self.a035 = 35
        self.a036 = 36
        self.a037 = 37
        self.a038 = 38
        self.a039 = 39
        self.a040 = 40
        self.a041 = 41
        self.a042 = 42
        self.a043 = 43
        self.a044 = 44
        self.a045 = 45
        self.a046 = 46
        self.a047 = 47
        self.a048 = 48
        self.a049 = 49
        self.a050 = 50
        self.a051 = 51
        self.a052 = 52
        self.a053 = 53
        self.a054 = 54
        self.a055 = 55
        self.a056 = 56
        self.a057 = 57
        self.a058 = 58
        self.a059 = 59
        self.a060 = 60
        self.a061 = 61
        self.a062 = 62
        self.a063 = 63


class LazyW64(W64):
    def __init__(self, go: bool) -> None:
        self.go = go
        if go:
            super().__init__()


class W65:
    def __init__(self) -> None:
        self.a000 = 0
        self.a001 = 1
        self.a002 = 2
        self.a003 = 3
        self.a004 = 4
        self.a005 = 5
        self.a006 = 6
        self.a007 = 7
        self.a008 = 8
        self.a009 = 9
        self.a010 = 10
        self.a011 = 11
        self.a012 = 12
        self.a013 = 13
        self.a014 = 14
        self.a015 = 15
        self.a016 = 16
        self.a017 = 17
        self.a018 = 18
        self.a019 = 19
        self.a020 = 20
        self.a021 = 21
        self.a022 = 22
        self.a023 = 23
        self.a024 = 24
        self.a025 = 25
        self.a026 = 26
        self.a027 = 27
        self.a028 = 28
        self.a029 = 29
        self.a030 = 30
        self.a031 = 31
        self.a032 = 32
        self.a033 = 33
        self.a034 = 34
        self.a035 = 35
        self.a036 = 36
        self.a037 = 37
        self.a038 = 38
        self.a039 = 39
        self.a040 = 40
        self.a041 = 41
        self.a042 = 42
        self.a043 = 43
        self.a044 = 44
        self.a045 = 45
        self.a046 = 46
        self.a047 = 47
        self.a048 = 48
        self.a049 = 49
        self.a050 = 50
        self.a051 = 51
        self.a052 = 52
        self.a053 = 53
        self.a054 = 54
        self.a055 = 55
        self.a056 = 56
        self.a057 = 57
        self.a058 = 58
        self.a059 = 59
        self.a060 = 60
        self.a061 = 61
        self.a062 = 62
        self.a063 = 63
        self.a064 = 64


class LazyW65(W65):
    def __init__(self, go: bool) -> None:
        self.go = go
        if go:
            super().__init__()


class W128:
    def __init__(self) -> None:
        self.a000 = 0
        self.a001 = 1
        self.a002 = 2
        self.a003 = 3
        self.a004 = 4
        self.a005 = 5
        self.a006 = 6
        self.a007 = 7
        self.a008 = 8
        self.a009 = 9
        self.a010 = 10
        self.a011 = 11
        self.a012 = 12
        self.a013 = 13
        self.a014 = 14
        self.a015 = 15
        self.a016 = 16
        self.a017 = 17
        self.a018 = 18
        self.a019 = 19
        self.a020 = 20
        self.a021 = 21
        self.a022 = 22
        self.a023 = 23
        self.a024 = 24
        self.a025 = 25
        self.a026 = 26
        self.a027 = 27
        self.a028 = 28
        self.a029 = 29
        self.a030 = 30
        self.a031 = 31
        self.a032 = 32
        self.a033 = 33
        self.a034 = 34
        self.a035 = 35
        self.a036 = 36
        self.a037 = 37
        self.a038 = 38
        self.a039 = 39
        self.a040 = 40
        self.a041 = 41
        self.a042 = 42
        self.a043 = 43
        self.a044 = 44
        self.a045 = 45
        self.a046 = 46
        self.a047 = 47
        self.a048 = 48
        self.a049 = 49
        self.a050 = 50
        self.a051 = 51
        self.a052 = 52
        self.a053 = 53
        self.a054 = 54
        self.a055 = 55
        self.a056 = 56
        self.a057 = 57
        self.a058 = 58
        self.a059 = 59
        self.a060 = 60
        self.a061 = 61
        self.a062 = 62
        self.a063 = 63
        self.a064 = 64
        self.a065 = 65
        self.a066 = 66
        self.a067 = 67
        self.a068 = 68
        self.a069 = 69
        self.a070 = 70
        self.a071 = 71
        self.a072 = 72
        self.a073 = 73
        self.a074 = 74
        self.a075 = 75
        self.a076 = 76
        self.a077 = 77
        self.a078 = 78
        self.a079 = 79
        self.a080 = 80
        self.a081 = 81
        self.a082 = 82
        self.a083 = 83
        self.a084 = 84
        self.a085 = 85
        self.a086 = 86
        self.a087 = 87
        self.a088 = 88
        self.a089 = 89
        self.a090 = 90
        self.a091 = 91
        self.a092 = 92
        self.a093 = 93
        self.a094 = 94
        self.a095 = 95
        self.a096 = 96
        self.a097 = 97
        self.a098 = 98
        self.a099 = 99
        self.a100 = 100
        self.a101 = 101
        self.a102 = 102
        self.a103 = 103
        self.a104 = 104
        self.a105 = 105
        self.a106 = 106
        self.a107 = 107
        self.a108 = 108
        self.a109 = 109
        self.a110 = 110
        self.a111 = 111
        self.a112 = 112
        self.a113 = 113
        self.a114 = 114
        self.a115 = 115
        self.a116 = 116
        self.a117 = 117
        self.a118 = 118
        self.a119 = 119
        self.a120 = 120
        self.a121 = 121
        self.a122 = 122
        self.a123 = 123
        self.a124 = 124
        self.a125 = 125
        self.a126 = 126
        self.a127 = 127


class LazyW128(W128):
    def __init__(self, go: bool) -> None:
        self.go = go
        if go:
            super().__init__()


class W129:
    def __init__(self) -> None:
        self.a000 = 0
        self.a001 = 1
        self.a002 = 2
        self.a003 = 3
        self.a004 = 4
        self.a005 = 5
        self.a006 = 6
        self.a007 = 7
        self.a008 = 8
        self.a009 = 9
        self.a010 = 10
        self.a011 = 11
        self.a012 = 12
        self.a013 = 13
        self.a014 = 14
        self.a015 = 15
        self.a016 = 16
        self.a017 = 17
        self.a018 = 18
        self.a019 = 19
        self.a020 = 20
        self.a021 = 21
        self.a022 = 22
        self.a023 = 23
        self.a024 = 24
        self.a025 = 25
        self.a026 = 26
        self.a027 = 27
        self.a028 = 28
        self.a029 = 29
        self.a030 = 30
        self.a031 = 31
        self.a032 = 32
        self.a033 = 33
        self.a034 = 34
        self.a035 = 35
        self.a036 = 36
        self.a037 = 37
        self.a038 = 38
        self.a039 = 39
        self.a040 = 40
        self.a041 = 41
        self.a042 = 42
        self.a043 = 43
        self.a044 = 44
        self.a045 = 45
        self.a046 = 46
        self.a047 = 47
        self.a048 = 48
        self.a049 = 49
        self.a050 = 50
        self.a051 = 51
        self.a052 = 52
        self.a053 = 53
        self.a054 = 54
        self.a055 = 55
        self.a056 = 56
        self.a057 = 57
        self.a058 = 58
        self.a059 = 59
        self.a060 = 60
        self.a061 = 61
        self.a062 = 62
        self.a063 = 63
        self.a064 = 64
        self.a065 = 65
        self.a066 = 66
        self.a067 = 67
        self.a068 = 68
        self.a069 = 69
        self.a070 = 70
        self.a071 = 71
        self.a072 = 72
        self.a073 = 73
        self.a074 = 74
        self.a075 = 75
        self.a076 = 76
        self.a077 = 77
        self.a078 = 78
        self.a079 = 79
        self.a080 = 80
        self.a081 = 81
        self.a082 = 82
        self.a083 = 83
        self.a084 = 84
        self.a085 = 85
        self.a086 = 86
        self.a087 = 87
        self.a088 = 88
        self.a089 = 89
        self.a090 = 90
        self.a091 = 91
        self.a092 = 92
        self.a093 = 93
        self.a094 = 94
        self.a095 = 95
        self.a096 = 96
        self.a097 = 97
        self.a098 = 98
        self.a099 = 99
        self.a100 = 100
        self.a101 = 101
        self.a102 = 102
        self.a103 = 103
        self.a104 = 104
        self.a105 = 105
        self.a106 = 106
        self.a107 = 107
        self.a108 = 108
        self.a109 = 109
        self.a110 = 110
        self.a111 = 111
        self.a112 = 112
        self.a113 = 113
        self.a114 = 114
        self.a115 = 115
        self.a116 = 116
        self.a117 = 117
        self.a118 = 118
        self.a119 = 119
        self.a120 = 120
        self.a121 = 121
        self.a122 = 122
        self.a123 = 123
        self.a124 = 124
        self.a125 = 125
        self.a126 = 126
        self.a127 = 127
        self.a128 = 128


class LazyW129(W129):
    def __init__(self, go: bool) -> None:
        self.go = go
        if go:
            super().__init__()


class Base:
    def __init__(self) -> None:
        self.ok = True
        self.peek()

    def peek(self) -> None:
        pass


class Late65(Base):
    def __init__(self) -> None:
        super().__init__()
        self.b00 = 0
        self.b01 = 1
        self.b02 = 2
        self.b03 = 3
        self.b04 = 4
        self.b05 = 5
        self.b06 = 6
        self.b07 = 7
        self.b08 = 8
        self.b09 = 9
        self.b10 = 10
        self.b11 = 11
        self.b12 = 12
        self.b13 = 13
        self.b14 = 14
        self.b15 = 15
        self.b16 = 16
        self.b17 = 17
        self.b18 = 18
        self.b19 = 19
        self.b20 = 20
        self.b21 = 21
        self.b22 = 22
        self.b23 = 23
        self.b24 = 24
        self.b25 = 25
        self.b26 = 26
        self.b27 = 27
        self.b28 = 28
        self.b29 = 29
        self.b30 = 30
        self.b31 = 31
        self.b32 = 32
        self.b33 = 33
        self.b34 = 34
        self.b35 = 35
        self.b36 = 36
        self.b37 = 37
        self.b38 = 38
        self.b39 = 39
        self.b40 = 40
        self.b41 = 41
        self.b42 = 42
        self.b43 = 43
        self.b44 = 44
        self.b45 = 45
        self.b46 = 46
        self.b47 = 47
        self.b48 = 48
        self.b49 = 49
        self.b50 = 50
        self.b51 = 51
        self.b52 = 52
        self.b53 = 53
        self.b54 = 54
        self.b55 = 55
        self.b56 = 56
        self.b57 = 57
        self.b58 = 58
        self.b59 = 59
        self.b60 = 60
        self.b61 = 61
        self.b62 = 62
        self.b63 = 63
        self.b64 = 64

    def peek(self) -> None:
        self.b64 = -1
        print("peek", hasattr(self, "b63"), hasattr(self, "b64"))


def count(o: W64 | W65 | W128 | W129 | Base) -> tuple[int, str, str]:
    names: list[str] = []
    if isinstance(o, W64):
        for k, v in vars(o).items():
            names.append(k)
    elif isinstance(o, W65):
        for k, v in vars(o).items():
            names.append(k)
    elif isinstance(o, W128):
        for k, v in vars(o).items():
            names.append(k)
    elif isinstance(o, W129):
        for k, v in vars(o).items():
            names.append(k)
    else:
        for k, v in vars(o).items():
            names.append(k)
    return (len(names), names[0], names[-1])


def main() -> None:
    a = LazyW64(False)
    b = LazyW65(False)
    c = LazyW128(False)
    d = LazyW129(False)
    print(hasattr(a, "a063"), hasattr(b, "a064"), hasattr(c, "a127"), hasattr(d, "a128"))
    a.a063 = 1
    b.a064 = 2
    setattr(c, ["a127"][0], 3)
    d.a128 = 4
    setattr(d, ["a064"][0], 5)
    print(hasattr(a, "a063"), hasattr(b, "a064"), hasattr(c, "a127"), hasattr(d, "a128"), hasattr(d, "a127"))
    print(count(a), count(b), count(c), count(d))
    print(count(LazyW64(True)), count(LazyW65(True)), count(LazyW128(True)), count(LazyW129(True)))
    e = Late65()
    print(count(e), e.b64)


if __name__ == "__main__":
    main()
