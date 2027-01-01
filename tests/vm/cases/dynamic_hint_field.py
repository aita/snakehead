# SPDX-License-Identifier: MIT
# snakehead: mode=python
class P:
    x: int

    def __init__(self, x: int) -> None:
        self.x = x


p = P(1)
p.x = "a"
print(p.x)
