# error: 15:14: a positional sub-pattern of P() that is for the InitVar w, which the object does not have, is not supported: name the fields
from dataclasses import InitVar, dataclass


@dataclass
class P:
    w: InitVar[int]
    q: int = 1

    def __post_init__(self, w: int) -> None:
        self.q += w

def main() -> None:
    match P(5):
        case P(a):
            print(a)


main()
