"""OSError made from an errno: the subclass it is, its attributes and its text."""

import sys


class DeviceError(OSError):
    pass


class NamedError(OSError):
    def __init__(self, path: str) -> None:
        super().__init__(5, "input/output", path)
        self.path = path


def name(x: object) -> str:
    if isinstance(x, str):
        return repr(x)
    if isinstance(x, int):
        return f"int {x}"
    return "none" if x is None else "?"


def show(e: OSError) -> None:
    print(type(e).__name__, str(e), repr(e), len(e.args))
    print(" ", e.errno, e.strerror, name(e.filename), name(e.filename2))


def main() -> None:
    show(OSError())
    show(OSError("only a text"))
    show(OSError(2))
    show(OSError(2, "No such file or directory"))
    show(OSError(2, "No such file or directory", "a.txt"))
    show(OSError(2, "No such file or directory", None))
    if sys.platform != "win32":   # (there CPython prints the None: [WinError None])
        show(OSError(17, "File exists", "a'b.txt", None, "c.txt"))
    show(OSError(13, "Permission denied", 3))
    show(OSError(1, "Operation not permitted", "x"))
    show(OSError(9999, "unknown"))
    show(OSError(0, "zero"))
    show(OSError(2, ""))
    show(FileNotFoundError(17, "not mapped", "x"))
    show(DeviceError(2, "stays itself", "dev"))
    show(NamedError("n.txt"))
    for code in [2, 17, 13, 1, 21, 20,
                 4, 32, 10, 3, 22]:
        print(type(OSError(code, "x")).__name__)
    try:
        raise OSError(2, "No such file or directory", "missing")
    except FileNotFoundError as e:
        print("caught", e, e.errno == 2)
    try:
        raise OSError(17, "File exists")
    except (NotADirectoryError, FileExistsError) as e:
        print("caught", type(e).__name__, name(e.filename))
    try:
        raise NamedError("deep")
    except OSError as e:
        number = e.errno
        if number is not None:
            print(number + 1, e.strerror)


main()
