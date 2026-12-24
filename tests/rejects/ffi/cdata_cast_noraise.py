# error: 9:18: f is claimed @noraise (line 7), but this may raise
from snakehead.pragma import noraise

from _mod import ffi, lib


@noraise
def f(n: int) -> float:
    return float(ffi.cast("double", n))


def main() -> None:
    lib.reset()
    print(f(3))


if __name__ == "__main__":
    main()
