"""Names imported only under `if TYPE_CHECKING:`: CPython never binds them, and 3.14
evaluates annotations lazily, so they may be named in annotations of every kind (a module
variable's, a dataclass field's, a parameter's, a return's, a local's, a string annotation, a
type parameter's bound); a read at run time raises NameError (tests/cases/type_checking_reads.py). A
parameter or a comprehension variable of the same name is a name of its own."""
from dataclasses import dataclass
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    import math
    from string import Template

shown: Template | None = None


@dataclass
class Page:
    title: "Template | None"
    parts: list[Template]


def first[T: Template](a: T, rest: "list[Template] | None" = None) -> Template:
    kept: Template = a
    return kept


def shifted(math: int) -> int:
    return math + 1


def squares() -> list[int]:
    return [math * math for math in range(4)]


def main() -> None:
    page = Page(None, [])
    print(page.title is None, len(page.parts), shown is None)
    print(shifted(2), squares())


if __name__ == "__main__":
    main()
