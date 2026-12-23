"""dataclasses.replace() whose change rebinds the variable it reads: the object is the one before
the change."""

from dataclasses import dataclass, replace


@dataclass
class P:
    x: int
    y: int


origin = P(1, 2)


def move() -> int:
    global origin
    origin = P(50, 60)
    return 9


def local() -> P:
    p = P(3, 4)

    def change() -> int:
        nonlocal p
        p = P(70, 80)
        return 5

    return replace(p, x=change())


def main() -> None:
    print(replace(origin, x=move()), origin, local())


if __name__ == "__main__":
    main()
