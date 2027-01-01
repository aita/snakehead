# SPDX-License-Identifier: MIT
"""Two functions have a local of one name: what one puts into it says nothing of the other's."""


def notes(lines: list[str]) -> dict[str, str]:
    out = {}
    for line in lines:
        out[line[:1]] = line
    return out


def marks(lines: list[str]) -> dict[str, str | None]:
    out: dict[str, str | None] = {}
    for line in lines:
        out[line[:1]] = line if line > "b" else None
        out[line[1:2]] = None
    return out


def parts(n: int) -> list[int | None]:
    out: list[int | None] = []
    for i in range(n):
        out.append(None)
        out.append(i)
    return out


def counts(n: int) -> list[int]:
    out = []
    for i in range(n):
        out.append(i)
    return out


seen: list[str] = []


def see(x: str) -> None:
    seen.append(x)


def main() -> None:
    print(notes(["one", "two"]), marks(["ab", "cd"]), parts(2), counts(3))
    see("x")
    print(seen)


main()
