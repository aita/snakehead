"""The debugger views of snakehead::Int (runtime/debug/): tests/debug_test.py stops in show() under
gdb and lldb and reads its parameters, a small int, a big one of each sign and an int made by
arithmetic."""


def show(a: int, b: int, c: int, d: int) -> int:
    return a + b + c + d


def main() -> None:
    n = 3
    f = show   # (a value too: its parameters are ints of any size in the C++, not machine integers)
    print(f(-12345, 2**100 + 7, -(3**50), n * 4 + 1))


if __name__ == "__main__":
    main()
