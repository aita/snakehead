"""A call at a top that reads a name of the cycle not bound yet (PR 4c): late_b's top calls
get(), which reads late_a.LIMIT while late_a is still at its import of late_b. The check in get()
raises CPython's AttributeError there."""
import late_a


def main() -> None:
    print(late_a.LIMIT)


if __name__ == "__main__":
    main()
