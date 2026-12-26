# SPDX-License-Identifier: MIT
"""Typed code calls methods of a dynamic class, by keyword and with defaults, where the program stores by a name made as it runs."""
from puts import Up, put


class Below(Up):
    def more(self) -> int:
        return self.twice(by=3) + self.again()


def show(u: Up) -> None:
    print(u.twice(), u.twice(3, by=4), u.twice(n=2), u.again())


u = Up()
b = Below()
show(u)
show(b)
print(b.more())
put(u, "tw" + "ice")
put(b, "tw" + "ice")
show(u)
show(b)
print(b.more())
