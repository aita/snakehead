# error: 9:5: Event, printed, has a field of Any: narrow the field before printing the class
from dataclasses import dataclass
from typing import Any


@dataclass
class Event:
    kind: str
    payload: Any = None


def main() -> None:
    e = Event("go", 5)
    print(e)


if __name__ == "__main__":
    main()
