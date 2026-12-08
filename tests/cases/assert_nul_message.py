"""An assert message is a str, which may hold a NUL: AssertionError's text keeps every character.
"""


def main() -> None:
    try:
        assert False, "a\x00b"
    except AssertionError as e:
        print(repr(str(e)))
        print(len(str(e)))


if __name__ == "__main__":
    main()
