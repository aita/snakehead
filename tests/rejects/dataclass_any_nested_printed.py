# error: 10:5: Event, printed, has a field of Any (a dict[str, Any]): narrow the field before printing the class
from dataclasses import dataclass, field
from typing import Any


@dataclass
class Event:
    kind: str
    # an Any inside the field's type has no text in the generated __repr__ either
    data: dict[str, Any] = field(default_factory=dict)


def main() -> None:
    e = Event("go")
    e.data["n"] = 5
    print(e)


if __name__ == "__main__":
    main()
