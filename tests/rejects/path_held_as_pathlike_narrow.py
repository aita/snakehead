# error: 10:23: narrow() of a PathLike | PurePath | str with a PurePath is not supported yet: one may be held there as the Protocol PathLike, which it would not see
# SPDX-License-Identifier: MIT
import os
from pathlib import PurePath

from snakehead.types import narrow


def text(p: str | os.PathLike[str] | PurePath) -> str:
    return str(narrow(PurePath, p))


print(text(PurePath("a")))
