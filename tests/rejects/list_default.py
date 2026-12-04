# error: 4:34: a default value must be a constant: a mutable default (a list, dict or set) is one object CPython makes when the def runs and every call shares; not supported, default to None and make it in the body
"""A list default: the error is about the default, not a module constant."""

def add(n: int, acc: list[int] = []) -> list[int]:
    acc.append(n)
    return acc


def main() -> None:
    print(add(1))


if __name__ == "__main__":
    main()
