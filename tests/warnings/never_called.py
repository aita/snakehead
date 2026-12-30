"""The warning of an unannotated function never called (inference, D7)."""


def unused(a, b):
    return a + b


def main() -> None:
    print("ok")


if __name__ == "__main__":
    main()
