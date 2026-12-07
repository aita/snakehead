# error: 3:6: @final needs `from typing import final`
class Node:
    @final
    def step(self) -> int:
        return 1
