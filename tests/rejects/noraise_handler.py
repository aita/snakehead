# error: 10:16: parse is claimed @noraise (line 5), but this may raise ValueError
from snakehead.pragma import noraise


@noraise
def parse(s: str) -> int:
    try:
        return int(s)
    except ValueError:
        return int(s.strip())   # the handler is outside the try
