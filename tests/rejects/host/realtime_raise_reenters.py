# error: 14:26: check is claimed @realtime (line 11), but this calls notify, which calls the host function emit, which can re-enter script code (line 7)
from snakehead import realtime
from host import Node, emit


def notify(n: Node) -> str:
    emit(n)
    return "notified"


@realtime
def check(n: Node, k: int) -> None:
    if k < 0:
        raise ValueError(notify(n))
