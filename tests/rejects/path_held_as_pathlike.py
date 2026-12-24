# error: 9:22: isinstance() of a PathLike | PurePath | str with a PurePath is not supported yet: one may be held there as the Protocol PathLike, which it would not see
# SPDX-License-Identifier: MIT
import os
from pathlib import PurePath


def kind(p: str | os.PathLike[str] | PurePath) -> str:
    # True under CPython for the path below, held as an os.PathLike[str]
    if isinstance(p, PurePath):
        return "path"
    return "other"


held: list[str | os.PathLike[str]] = [PurePath("a"), "b"]
for h in held:
    print(kind(h))
