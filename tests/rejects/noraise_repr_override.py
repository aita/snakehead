# error: 17:12: show is claimed @noraise (line 15), but this may raise ValueError
from snakehead.pragma import noraise


class K:
    def __repr__(self) -> str:
        return "K"


class K2(K):
    def __repr__(self) -> str:
        raise ValueError("no repr")


@noraise
def show(b: K) -> str:
    return repr(b)
