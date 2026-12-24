# error: 9:14: isinstance() of a PathLike | PurePath | str with a PurePath is not supported yet: one may be held there as the Protocol PathLike, which it would not see
# SPDX-License-Identifier: MIT
import os
from pathlib import PurePath


def kind(p: str | os.PathLike[str] | PurePath) -> str:
    match p:
        case PurePath():
            return "path"
        case _:
            return "other"


print(kind(PurePath("a")))
