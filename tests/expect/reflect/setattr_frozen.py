# expect: FrozenInstanceError: cannot assign to field 'name'
# expect-line: 17
# expect-cpython: FrozenInstanceError
"""SPEC.md 4.3 row 20: setattr() into a frozen dataclass: CPython's
dataclasses.FrozenInstanceError (an AttributeError) on both sides."""
from dataclasses import dataclass


@dataclass(frozen=True)
class Label:
    name: str
    size: int = 1


def main() -> None:
    lab = Label("a")
    setattr(lab, "na" + "me", "b")
    print(lab.name)


if __name__ == "__main__":
    main()
