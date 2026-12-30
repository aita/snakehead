# SPDX-License-Identifier: MIT
# A body of `...` gives None, as one of pass does.
class A:
    def hook(self) -> None: ...
    def two(self) -> None:
        """Doc."""
        ...
def todo() -> None: ...
def after(x: int) -> None:
    print(x)
    ...
A().hook()
A().two()
todo()
after(3)
