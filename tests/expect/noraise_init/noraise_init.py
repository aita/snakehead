# expect: a @noraise host method raised ValueError
"""A host class's constructor claimed @noraise that reports an error all the same: nothing tests for
it where the object is made, so the runtime stops the program there (the fatal error "a host broke
its contract"). An int that does not convert is no error of the constructor's: the call's own."""
from marks import Mark


def made(n: int) -> int:
    try:
        return Mark(n).n
    except OverflowError as e:
        print("OverflowError:", e)
    return -1


def main() -> None:
    print(made(3))
    print(made(2**70))
    print(made(-1))
    print("not reached")


if __name__ == "__main__":
    main()
