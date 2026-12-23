"""int.to_bytes(): both orders, signed, ints of any size, and CPython's errors."""

from typing import Literal


def show(n: int, length: int, order: Literal["little", "big"], signed: bool) -> None:
    try:
        print(n, length, order, signed, n.to_bytes(length, order, signed=signed).hex())
    except (OverflowError, ValueError) as e:
        print(n, length, order, signed, type(e).__name__, e)


def main() -> None:
    for n in [
        0,
        1,
        127,
        128,
        255,
        256,
        -1,
        -128,
        -129,
        2**31,
        2**63,
        -(2**63),
        2**64 - 1,
        2**100 + 5,
        -(2**100),
    ]:
        for length in [0, 1, 2, 8, 9, 16]:
            show(n, length, "little", False)
            show(n, length, "little", True)
            show(n, length, "big", False)
            show(n, length, "big", True)
    show(5, -1, "big", False)
    show(5, 2**63, "big", False)
    show(5, -(2**70), "big", False)
    print(
        (5).to_bytes(),
        (513).to_bytes(3),
        (513).to_bytes(byteorder="little", length=2),
        True.to_bytes(2, "big"),
    )
    print(
        len((7).to_bytes(1000, "little")), (-7).to_bytes(20, "big", signed=True).hex()
    )


if __name__ == "__main__":
    main()
