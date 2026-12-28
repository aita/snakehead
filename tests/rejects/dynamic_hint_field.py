# error: 15:7: expected int, got str
# SPDX-License-Identifier: MIT
# snakehead: dynamic



class P:
    x: int

    def __init__(self, x: int) -> None:
        self.x = x


p = P(1)
p.x = "a"
print(p.x)
