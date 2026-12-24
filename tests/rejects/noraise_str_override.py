# error: 17:15: show is claimed @noraise (line 15), but this calls K2.__str__, which raises ValueError (line 12)
from snakehead.pragma import noraise


class K:
    def __str__(self) -> str:
        return "K"


class K2(K):
    def __str__(self) -> str:
        raise ValueError("no str")


@noraise
def show(b: K) -> str:
    return f"{b}"
