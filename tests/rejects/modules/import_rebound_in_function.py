# error: 7:29: from lib.rebinds import X inside a function: some function of lib.rebinds rebinds X
# CPython's import inside a function copies the value X has when it runs
import lib.rebinds


def late() -> int:
    from lib.rebinds import X
    return X


def main() -> None:
    lib.rebinds.bump()
    print(late())


if __name__ == "__main__":
    main()
