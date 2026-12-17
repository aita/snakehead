# expect: ValueError: int() result does not fit in 64 bits (Snakehead's int is 64-bit, SPEC.md 8.1): 'fffffffffffffffff'
# expect-line: 18
"""int() of a str whose value is beyond 64 bits raises a catchable ValueError (;
SPEC.md 8.1 item 20), where CPython gives the larger int: it was an OverflowError
fault. The largest and smallest 64-bit values still convert."""


def main() -> None:
    print(int("9223372036854775807"), int("-9223372036854775808"))
    try:
        print(int("9223372036854775808"))
    except ValueError as e:
        print("caught", e)
    try:
        print(int("1" * 70, 2))
    except ValueError as e:
        print("caught", e)
    print(int("f" * 17, 16))


if __name__ == "__main__":
    main()
