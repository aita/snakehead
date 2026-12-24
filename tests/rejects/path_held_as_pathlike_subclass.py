# error: 8:26: isinstance() of a PathLike | PurePath | str with a PurePath is not supported yet: one may be held there as the Protocol PathLike, which it would not see
# SPDX-License-Identifier: MIT
import os
from pathlib import Path, PurePath


def kind(p: str | os.PathLike[str] | PurePath) -> bool:
    return isinstance(p, Path)


print(kind(Path("a")))
