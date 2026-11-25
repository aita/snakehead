# error: 5:34: expected Literal['fast', 'slow'], got Literal['medium']
from typing import Literal

def main() -> None:
    m: Literal["fast", "slow"] = "medium"
    print(m)
