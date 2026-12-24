"""Names equal to macros of the C and C++ headers: module variables, parameters, locals,
functions, fields and classes named M_PI, DBL_MAX, EINVAL, SEEK_SET, PATH_MAX, errno, stdin ...
build and run as any other name."""

M_PI: float = 3.14159
DBL_MAX: float = 1.5
EINVAL: int = 22
SEEK_SET: int = 0
PATH_MAX: int = 4096


def FLT_MAX(EOF: int, NULL: int = 7) -> int:
    ULONG_MAX = EOF + NULL
    return ULONG_MAX


def errno(stdin: int) -> int:
    return stdin * 2


class CLOCK_REALTIME:
    def __init__(self, EPERM: int) -> None:
        self.EACCES = EPERM + 1
        self.M_E = 2.71

    def stdout(self, R_OK: int) -> int:
        return self.EACCES + R_OK


class PATH_MAX_:
    def __init__(self) -> None:
        self.LC_ALL = 3


class INTPTR_MAX(CLOCK_REALTIME):
    pass


# MSVC's own keywords, which it knows with one underscore too
def _leave(_try: int, _finally: int = 2) -> int:
    _int64 = _try + _finally
    return _int64


class _Based:
    def __init__(self, _super: int) -> None:
        self._asm = _super
        self._except = [_super]

    def _raise(self, _inline: int) -> int:
        return self._asm + _inline + self._except[0]


def main() -> None:
    print(_leave(1), _leave(1, _finally=5), _Based(3)._raise(4))
    print(M_PI, DBL_MAX, EINVAL, SEEK_SET, PATH_MAX)
    print(FLT_MAX(1), FLT_MAX(1, NULL=2), errno(21))
    c = CLOCK_REALTIME(5)
    print(c.EACCES, c.M_E, c.stdout(10))
    d = INTPTR_MAX(1)
    print(d.EACCES, PATH_MAX_().LC_ALL)
    _environ = 1
    _doserrno = _environ + 1
    print(_environ, _doserrno)
    STDIN_FILENO = [EINVAL, SEEK_SET]
    print(STDIN_FILENO, [M_PI for M_PI in range(3)])


if __name__ == "__main__":
    main()
