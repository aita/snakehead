# error: 7:9: Return statement in function which does not return
from typing import Never


def stop(code: int) -> Never:
    if code == 0:
        return
    raise ValueError(code)


stop(1)
