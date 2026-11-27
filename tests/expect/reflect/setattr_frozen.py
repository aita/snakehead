# expect: AttributeError: cannot assign to field 'name'
# expect-line: 16
"""section 6: setattr() into a frozen dataclass: CPython's FrozenInstanceError (an
AttributeError), a fault in compiled code."""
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
