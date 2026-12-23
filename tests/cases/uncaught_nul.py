# The report of an uncaught exception writes a NUL of its message, and what follows it.
def main() -> None:
    try:
        raise ValueError("a\x00z")
    except ValueError as e:
        print(repr(str(e)), len(str(e)))
    raise ValueError("a\x00z")


main()
